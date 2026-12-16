"""Regression cases for actual Helm, including hook ordering and pod selectors."""
import json
from pathlib import Path
import subprocess
import yaml

out = Path("dist")
out.mkdir(exist_ok=True)
chart = 'charts/redmine'

class UniqueKeys(yaml.SafeLoader):
    def construct_mapping(self, node, deep=False):
        mapping = super().construct_mapping(node, deep=deep)
        assert len(mapping) == len(node.value), f"duplicate YAML key at {node.start_mark}"
        return mapping


def one(docs, kind):
    items = [d for d in docs if d['kind'] == kind]
    assert len(items) == 1, (kind, len(items))
    return items[0]


def render(name, *args, error=False, release='redmine', kube='1.32.0'):
    r = subprocess.run(['helm','template',release,chart,'--kube-version',kube,*args],
                       text=True,capture_output=True)
    if error:
        assert r.returncode != 0, name + ' should have failed'
        return
    assert r.returncode == 0, r.stderr
    docs=[x for x in yaml.load_all(r.stdout, Loader=UniqueKeys) if x]
    ids=[(x['kind'],x['metadata']['name']) for x in docs]
    assert len(set(ids))==len(ids)
    native=[]
    for d in docs:
        kind=d['kind']
        spec=d['spec']
        if kind not in ['HTTPRoute','ServiceMonitor']:
            native.append(d)
        if kind=='CronJob':
            spec=spec['jobTemplate']['spec']
        if kind == 'Pod':
            pod = spec
            assert d['metadata']['annotations']['helm.sh/hook'] == 'test'
            assert 'volumes' not in pod and 'env' not in pod['containers'][0]
        elif 'template' in spec:
            pod = spec['template']['spec']
        else:
            continue
        assert pod['automountServiceAccountToken'] is False
        assert pod['securityContext']['runAsNonRoot'] is True
        assert pod['securityContext']['seccompProfile']['type'] == 'RuntimeDefault'
        names=[v['name'] for v in pod.get('volumes',[])]
        assert len(names)==len(set(names))
        for c in pod['containers']+pod.get('initContainers',[]):
            assert c['securityContext']['allowPrivilegeEscalation'] is False
            assert c['securityContext']['capabilities']['drop'] == ['ALL']
            assert {'cpu', 'memory'} <= c['resources']['requests'].keys()
            assert c['resources']['limits']['memory']
            assert 'envFrom' not in c
            if c['name'] not in ('redmine','bootstrap','migrate','imap','scm'):
                assert c['securityContext']['readOnlyRootFilesystem'] is True
            else:
                assert 'command' not in c and not c['securityContext'].get('readOnlyRootFilesystem')
            if c['name'] in ('upload', 'download', 'fetch-plugins-1'):
                keys = {e['name']: e['valueFrom']['secretKeyRef'] for e in c['env'] if 'valueFrom' in e}
                assert set(keys) == {'AWS_ACCESS_KEY_ID','AWS_SECRET_ACCESS_KEY','AWS_SESSION_TOKEN'}
                assert [k for k in keys if keys[k]['optional']] == ['AWS_SESSION_TOKEN']
            for m in c.get('volumeMounts',[]):
                assert m['name'] in names,m
            envs=[e['name'] for e in c.get('env',[])]
            assert len(envs)==len(set(envs)),envs
    (out/(name+'.yaml')).write_text(yaml.safe_dump_all(native))
    print(name, len(docs), 'objects')
    return docs

minimal=['-f','examples/minimal.yaml']
prod=['-f','examples/production.yaml']
docs=render('minimal',*minimal)
web=next(x for x in docs if x['kind']=='Deployment')
selector=web['spec']['selector']['matchLabels']
assert selector['app.kubernetes.io/component']=='web'
assert web['spec']['strategy']['type']=='Recreate'
jobs=[x for x in docs if x['kind']=='Job']
assert {x['metadata']['annotations']['helm.sh/hook-weight'] for x in jobs}=={'-10','-5'}
for job in jobs:
    labels=job['spec']['template']['metadata']['labels']
    assert not all(labels.get(k)==v for k,v in selector.items())
assert not any(x['kind']=='Secret' for x in docs)
assert one(docs,'Service')['spec']['selector'] == selector
assert one(docs,'Pod')['metadata']['labels']['app.kubernetes.io/component'] == 'test'
assert 'rollingUpdate' not in web['spec']['strategy']
assert web['spec']['template']['spec']['containers'][0]['lifecycle']['preStop']['exec']['command'] == ['sleep','5']
assert not any(d['kind']=='Pod' for d in render('no-test',*minimal,'--set','tests.enabled=false'))
render('floor',*minimal,kube='1.27.0')
render('below-floor',*minimal,kube='1.26.9',error=True)
baseline = web['spec']['template']
for name, arg, changed in [('schedule','backup.schedule=5 3 * * *', False),
                           ('external','configuration.revision=rotated',True),
                           ('database','database.host=db2',True)]:
    result = render(name,*minimal,'--set-string',arg)
    assert (one(result,'Deployment')['spec']['template'] != baseline) == changed
restricted = render('egress',*minimal,'-f','examples/egress.yaml')
np = one(restricted,'NetworkPolicy')['spec']
assert np['policyTypes'] == ['Egress'] and 'ingress' not in np
assert [p['port'] for r in np['egress'] for p in r['ports']] == [53,53,5432]
custom = render('custom',*prod,'-f','examples/egress.yaml','--set',
                'serviceAccountName=redmine-ci,nameOverride=tracker,service.port=8090,rollout.drainSeconds=0',release='engineering')
app = one(custom,'Deployment')['spec']
assert 'replicas' not in app
assert app['strategy']['rollingUpdate'] == {'maxSurge':1,'maxUnavailable':0}
app_pod = app['template']['spec']
assert 'lifecycle' not in app_pod['containers'][0]
assert app_pod['serviceAccountName'] == 'redmine-ci'
labels = app['selector']['matchLabels']
assert labels == app['template']['metadata']['labels'] == app_pod['topologySpreadConstraints'][0]['labelSelector']['matchLabels']
assert labels['app.kubernetes.io/instance'] == 'engineering'
assert labels['app.kubernetes.io/name'] == 'tracker'
assert one(custom,'Pod')['spec']['containers'][0]['args'][-2:] == ['engineering-tracker','8090']
np = one(custom,'NetworkPolicy')['spec']
assert np['policyTypes'] == ['Ingress','Egress']
assert np['ingress'][0]['from'][-1]['podSelector']['matchLabels'] == one(custom,'Pod')['metadata']['labels']
assert np['podSelector']['matchLabels'] == labels == one(custom,'PodDisruptionBudget')['spec']['selector']['matchLabels']
ports = {port['name'] for c in app_pod['containers'] for port in c.get('ports',[])}
for svc in (x for x in custom if x['kind']=='Service'):
    assert svc['spec']['selector'] == labels
    assert svc['spec']['ports'][0]['targetPort'] in ports
    if svc['metadata']['name'].endswith('-metrics'):
        assert one(custom,'ServiceMonitor')['spec']['selector']['matchLabels'].items() <= svc['metadata']['labels'].items()
for engine,adapter,port in [('mysql','mysql2',3306),('sqlserver','sqlserver',1433),('postgresql','postgresql',5432)]:
    result=render(engine,*minimal,'--set','database.type='+engine)
    pod=next(x for x in result if x['kind']=='Deployment')['spec']['template']['spec']
    db=yaml.safe_load(next(e for e in pod['initContainers'][0]['env'] if e['name']=='DATABASE_TEMPLATE')['value'])
    assert db['production']['adapter']==adapter and db['production']['port']==port
render('ha',*prod)
docs=render('all',*prod,'-f','examples/integrations.yaml','-f','examples/keycloak.yaml','-f','examples/gateway.yaml','-f','tests/all.yaml')
assert {'HorizontalPodAutoscaler','ServiceMonitor','PodDisruptionBudget','NetworkPolicy','HTTPRoute'} <= {x['kind'] for x in docs}
assert len([x for x in docs if x['kind']=='CronJob'])==3

for doc in docs:
    spec = doc['spec']
    if doc['kind'] == 'CronJob':
        spec = spec['jobTemplate']['spec']
    if doc['kind'] == 'Pod':
        pod = spec
    elif 'template' in spec:
        pod = spec['template']['spec']
    else:
        continue
    for container in pod['containers'] + pod.get('initContainers', []):
        if container['name'] in ('prepare-config', 'redmine', 'migrate', 'bootstrap', 'imap', 'scm', 'http'):
            assert container['image'] == 'docker.io/library/redmine:7.0.4-trixie'

for d in docs:
    if d['kind'] not in ['Deployment','Job']:
        continue
    pod=d['spec']['template']['spec']
    init=pod['initContainers'][-1]
    assert init['name']=='prepare-extensions'
    ext=json.loads(next(e['value'] for e in init['env'] if e['name']=='EXTENSION_SPEC'))
    assert len(ext['plugins'])==3 and len(ext['themes'])==2
    assert '/usr/src/redmine/themes' in [x['mountPath'] for x in pod['containers'][0]['volumeMounts']]
recovery=['-f','examples/restore.yaml','--set','restore.snapshot=20261201T023000Z']
assert [x['kind'] for x in render('recover',*recovery,'--set','restore.confirmation=RESTORE_TO_EMPTY_TARGET')]==['Job']
render('unguarded',*recovery,error=True)
render('empty',error=True)
for arg in ['replicaCount=2','autoscaling.enabled=true','gatewayAPI.enabled=true','oidc.enabled=true','database.type=sqlite','smtp.enabled=true']:
    render(arg,*minimal,'--set',arg,error=True)
render('incompatible',*minimal,'-f','examples/keycloak.yaml','--set','image.tag=7.1.0-trixie',error=True)

for key in ('rollout.drainSeconds=60', 'rollout.minReadySeconds=1200',
            'podDisruptionBudget.enabled=true,podDisruptionBudget.minAvailable=2',
            'networkPolicy.egress.enabled=true', 'configuration.extraEnv[0].name=RAILS_LOG_TO_STDOUT',
            'configuration.extraEnv[0].name=X,configuration.extraEnv[1].name=X',
            'spreadAcrossNodes=true,topologySpreadConstraints[0].maxSkew=1'):
    render(key,*minimal,'--set',key,error=True)
render('restore-upgrade',*recovery,'--set','restore.confirmation=RESTORE_TO_EMPTY_TARGET','--is-upgrade',error=True)
