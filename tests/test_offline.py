"""Offline behavior checks. Run with python3 -m unittest discover -s tests."""
import copy
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import threading
import unittest
import zipfile
from http.server import BaseHTTPRequestHandler, HTTPServer
from unittest.mock import patch

import jsonschema
import yaml

chart = Path("charts/redmine")
sys.path.insert(0, str(chart / "files"))
import extensions as ext
import metrics

def merge(a, b):
    for k,v in b.items():
        if isinstance(v, dict) and isinstance(a.get(k), dict):
            merge(a[k], v)
        else:
            a[k] = copy.deepcopy(v)
    return a


class Schema(unittest.TestCase):
    def setUp(self):
        self.schema = json.loads((chart/"values.schema.json").read_text())
        self.base = yaml.safe_load((chart/"values.yaml").read_text())

    def test_examples(self):
        jsonschema.Draft7Validator.check_schema(self.schema)
        for f in [*Path("examples").glob("*.yaml"), Path("tests/all.yaml")]:
            for obj in yaml.safe_load_all(f.read_text()):
                if 'apiVersion' not in obj:
                    with self.subTest(path=f):
                        jsonschema.validate(merge(copy.deepcopy(self.base), obj), self.schema)

    def test_bad_values(self):
        for overlay in [{"database":{"type":"sqlite"}}, {"autoscaling":{"maxReplicas":0}},
                  {"gems":{"extra":[{"name":"unlocked","version":"~> 1.0"}]}},
                  {"persistence":{"accessModes":["ReadOnlyMany"]}}, {"wrongOption":True},
                  {"restore":{"snapshot":"../archive"}}, {"database":{"name":"<%= code %>"}},
                  {"extensions":{"plugins":[{"type":"git","url":"https://repo/a","ref":"main","name":"a"}]}},
                  {"extensions":{"themes":[{"type":"oci","name":"x","url":"oci://repo/theme"}]}}]:
            with self.subTest(bad=overlay), self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(merge(copy.deepcopy(self.base), overlay), self.schema)

    def test_workflows(self):
        for path in Path(".github/workflows").glob("*.yaml"):
            data = yaml.load(path.read_text(), Loader=yaml.BaseLoader)
            self.assertIn("on",data)
            self.assertIn("jobs",data)
            for job in data["jobs"].values():
                for step in job.get("steps",[]):
                    if "run" in step:
                        subprocess.run(["bash","-n"],input=step["run"],text=True,check=True)


class Extensions(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root=Path(tmp.name)
        self.work=self.root/"work"
        self.work.mkdir()
        self.archive=self.root/"plugins-0"

    def run_plugin(self, **kw):
        item=dict(type="s3",name="demo",sha256=hashlib.sha256(self.archive.read_bytes()).hexdigest())
        item.update(kw)
        ext.install(dict(plugins=[item],themes=[],limit=20000),self.work,self.root)

    def test_real_archives_and_retries(self):
        for typ in ("zip","tar"):
            if typ=="zip":
                with zipfile.ZipFile(self.archive,'w') as z:
                    z.writestr('folder/init.rb',typ)
            else:
                with tarfile.open(self.archive,'w:gz') as z:
                    item=tarfile.TarInfo('init.rb')
                    item.size=len(typ)
                    z.addfile(item,io.BytesIO(typ.encode()))
            self.run_plugin(type="oci")
            self.assertEqual((self.work/"plugins/demo/init.rb").read_text(),typ)

    def test_reject_bad_digest(self):
        self.archive.write_bytes(b"bad")
        with self.assertRaisesRegex(ValueError,'SHA256'):
            self.run_plugin(sha256="0"*64)

    def test_encoded_archives(self):
        for path in ["../entry","/entry","dir/../../entry","a\\..\\entry"]:
            with zipfile.ZipFile(self.archive,'w') as z:
                z.writestr(path,"bad")
            with self.assertRaisesRegex(ValueError,"invalid archive"):
                self.run_plugin()

    def test_links_and_limits(self):
        with zipfile.ZipFile(self.archive,'w',compression=zipfile.ZIP_DEFLATED) as z:
            z.writestr('init.rb','x'*50000)
        with self.assertRaisesRegex(ValueError,"size limit"):
            self.run_plugin()
        with tarfile.open(self.archive,'w:gz') as z:
            item=tarfile.TarInfo('init.rb')
            item.type=tarfile.SYMTYPE
            item.linkname="/etc/passwd"
            z.addfile(item)
        with self.assertRaisesRegex(ValueError,"link"):
            self.run_plugin()
        with zipfile.ZipFile(self.archive,'w') as z:
            item=zipfile.ZipInfo('link')
            item.external_attr=stat.S_IFLNK << 16
            z.writestr(item,'/tmp')
        with self.assertRaisesRegex(ValueError,"link"):
            self.run_plugin()

    def test_http_theme(self):
        with zipfile.ZipFile(self.archive,'w') as z:
            z.writestr('theme/stylesheets/application.css',"/* demo */")
        data=self.archive.read_bytes()
        theme=dict(type="archive", name="demo",url="https://example.org/theme",
                   sha256=hashlib.sha256(data).hexdigest())
        with patch("urllib.request.build_opener") as opener:
            opener.return_value.open.return_value=io.BytesIO(data)
            ext.install(dict(plugins=[],themes=[theme],limit=10000),self.work)
        self.assertTrue((self.work/'themes/demo/stylesheets/application.css').exists())

    def test_git_commit(self):
        repo=self.root/'repo'
        subprocess.run(["git","init","-q",str(repo)],check=True)
        (repo/"init.rb").write_text("ok")
        def git(*args):
            return subprocess.check_output(["git","-C",str(repo),*args],text=True).strip()
        git("add","init.rb")
        git("-c","user.name=test","-c","user.email=test@example.org","commit","-qm","fixture")
        sha=git("rev-parse","HEAD")
        # Replace transport in the test only. Run real fetch and checkout locally.
        original=subprocess.check_output
        def local(cmd,**kwargs):
            cmd=[repo.as_uri() if arg=="https://example.org/test" else arg for arg in cmd]
            kwargs["env"]["GIT_ALLOW_PROTOCOL"]="file"
            return original(cmd,**kwargs)
        with patch("subprocess.check_output",side_effect=local):
            self.archive.touch()
            self.run_plugin(type="git",url="https://example.org/test",ref=sha)
        self.assertEqual((self.work/"plugins/demo/init.rb").read_text(),"ok")
        self.assertFalse((self.work/"plugins/demo/.git").exists())

    def test_urls(self):
        for url in ["http://bad/test","https://user:pass@example.org/test","ssh://host/x"]:
            with self.assertRaises(ValueError):
                ext.check_url(url)


class Ops(unittest.TestCase):
    def test_metrics(self):
        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200 if self.path=="/login" else 404)
                self.end_headers()
        server=HTTPServer(("127.0.0.1",0),Handler)
        port=server.server_port
        t=threading.Thread(target=server.handle_request,daemon=True)
        t.start()
        self.assertIn(b"redmine_http_up 1",metrics.measure(port))
        t.join(5)
        server.server_close()
        self.assertIn(b"redmine_http_up 0",metrics.measure(port))

    def test_backup_scripts(self):
        for f in (chart/"files").glob("*.sh"):
            subprocess.run(["sh","-n",str(f)],check=True)
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            for d in ("stage","files","storage","bin"):
                (root/d).mkdir()
            def stub(name,cmd):
                path=root/"bin"/name
                path.write_text("#!/bin/sh\nset -e\n"+cmd+"\n")
                path.chmod(0o755)
            stub("pg_dump","echo example >database.dump")
            stub("pg_restore",'if [ "$1" != "--list" ]; then touch ../restored; fi')
            stub("psql",'echo "$TABLES"')
            stub("aws",'mkdir -p "$(dirname "$4")"; cp "$3" "$4"')
            env=dict(os.environ,PATH=str(root/"bin")+":"+os.environ["PATH"],PGDATABASE="recovery",
                     TABLES="0",S3_ROOT=str(root/"storage"))
            def run(name,ok=True):
                script=(chart/f"files/{name}.sh").read_text().replace("/stage",str(root/"stage")).replace("/files",str(root/"files"))
                result=subprocess.run(["sh","-ec",script],env=env,capture_output=True)
                self.assertEqual(result.returncode==0,ok,result.stderr)
            attachment=root/"files/report.txt"
            attachment.write_text("attachment")
            run("dump")
            run("upload")
            env["SNAPSHOT"]=(root/"stage/snapshot").read_text().strip()
            shutil.rmtree(root/"stage")
            (root/"stage").mkdir()
            run("download")
            run("restore",False)
            attachment.unlink()
            env["TABLES"]="1"
            run("restore",False)
            env["TABLES"]="0"
            (root/"stage/database.dump").write_bytes(b"corrupt")
            run("restore",False)
            self.assertFalse((root/"restored").exists())
            run("download")
            run("restore")
            self.assertEqual(attachment.read_text(),"attachment")
            self.assertTrue((root/"restored").exists())


class Release(unittest.TestCase):
    def test_versions(self):
        meta = yaml.safe_load((chart / "Chart.yaml").read_text())
        version = meta["version"]
        image = yaml.safe_load((chart / "values.yaml").read_text())["image"]
        self.assertEqual(image["tag"], meta["appVersion"] + "-trixie")
        official = image["repository"] + ":" + image["tag"]
        self.assertEqual(official, "docker.io/library/redmine:7.0.4-trixie")
        self.assertFalse(image["digest"])
        self.assertIn({"name": "redmine", "image": official},
                      yaml.safe_load(meta["annotations"]["artifacthub.io/images"]))
        self.assertIn(official.removeprefix('docker.io/'), Path("tests/cluster.sh").read_text())
        argo = yaml.safe_load(Path("examples/argocd.yaml").read_text())
        _, flux = yaml.safe_load_all(Path("examples/flux.yaml").read_text())
        self.assertEqual(argo['spec']['source']['targetRevision'], 'v'+version)
        self.assertEqual(flux['spec']['chart']['spec']['version'], version)
        self.assertIn('--version '+version, (chart / 'README.md').read_text())
        self.assertIn('--version '+version, Path('README.md').read_text())
        self.assertTrue(Path('CHANGELOG.md').read_text().startswith('# Redmine Helm '+version+'\n'))
        self.assertTrue(yaml.safe_load(meta['annotations']['artifacthub.io/changes']))

    def test_invalid_overrides(self):
        schema = json.loads((chart / "values.schema.json").read_text())
        for patch in [{'rollout':{'drainSeconds':-1}}, {'podDisruptionBudget':{'minAvailable':'101%'}},
                      {'podAnnotations':{'sample':False}}, {'serviceAccountName':'Bad Name'},
                      {'networkPolicy':{'egress':{'enabled':True,'rules':[{}]}}},
                      {'configuration':{'extraEnv':[{'name':'var','value':'X','valueFrom':{'fieldRef':{}}}]}}]:
            with self.subTest(patch=patch), self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(merge(yaml.safe_load((chart / 'values.yaml').read_text()), patch), schema)
