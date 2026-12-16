"""Regression cases for actual Helm, including hook ordering and pod selectors."""
import json
from pathlib import Path
import subprocess
import yaml

out = Path("dist")
out.mkdir(exist_ok=True)
chart = 'charts/redmine'

def render(name, *args, error=False):
    r = subprocess.run(['helm','template','redmine',chart,'--kube-version','1.32.0',*args],
                       text=True,capture_output=True)
    if error:
        assert r.returncode != 0, name + ' should have failed'
        return
    assert r.returncode == 0, r.stderr
    docs=[x for x in yaml.safe_load_all(r.stdout) if x]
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
        if 'template' not in spec:
            continue
        pod=spec['template']['spec']
        assert pod['automountServiceAccountToken'] is False
        names=[v['name'] for v in pod['volumes']]
        assert len(names)==len(set(names))
        for c in pod['containers']+pod.get('initContainers',[]):
            assert c['securityContext']['allowPrivilegeEscalation'] is False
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
for engine,adapter,port in [('mysql','mysql2',3306),('sqlserver','sqlserver',1433),('postgresql','postgresql',5432)]:
    result=render(engine,*minimal,'--set','database.type='+engine)
    pod=next(x for x in result if x['kind']=='Deployment')['spec']['template']['spec']
    db=yaml.safe_load(next(e for e in pod['initContainers'][0]['env'] if e['name']=='DATABASE_TEMPLATE')['value'])
    assert db['production']['adapter']==adapter and db['production']['port']==port
render('ha',*prod)
docs=render('all',*prod,'-f','examples/integrations.yaml','-f','examples/keycloak.yaml','-f','examples/gateway.yaml','-f','tests/all.yaml')
assert {'HorizontalPodAutoscaler','ServiceMonitor','PodDisruptionBudget','NetworkPolicy','HTTPRoute'} <= {x['kind'] for x in docs}
assert len([x for x in docs if x['kind']=='CronJob'])==3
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
render('incompatible',*minimal,'-f','examples/keycloak.yaml','--set','image.tag=7.0.4-trixie',error=True)
