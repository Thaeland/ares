import hashlib,json,pathlib,subprocess,sys,time
root=pathlib.Path.cwd(); out=root/'build/project-admission'; out.mkdir(parents=True,exist_ok=True)
def freeze():
 paths=subprocess.check_output(['git','ls-files','lib','test','pubspec.yaml','pubspec.lock'],text=True).splitlines()
 paths+=subprocess.check_output(['git','ls-files','--others','--exclude-standard','lib','test'],text=True).splitlines()
 return {p:hashlib.sha256((root/p).read_bytes()).hexdigest() for p in sorted(set(paths)) if (root/p).is_file()}
name=sys.argv[1]; args=sys.argv[2:]
cmd=['env','-u','PYTHONPATH','python3','/Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py','--','flutter']+args
before=freeze(); (out/(name+'-before.json')).write_text(json.dumps(before,indent=2)+'\n')
start=time.time()
with (out/(name+'.jsonl')).open('w') as stdout,(out/(name+'.stderr')).open('w') as stderr:
 try: result=subprocess.run(cmd,stdout=stdout,stderr=stderr,timeout=2400); code=result.returncode
 except subprocess.TimeoutExpired: code=124
after=freeze(); (out/(name+'-after.json')).write_text(json.dumps(after,indent=2)+'\n')
tests={}; done={}; errors=[]; terminal=[]
for line in (out/(name+'.jsonl')).read_text().splitlines():
 try:e=json.loads(line)
 except ValueError:continue
 if e.get('type')=='testStart': tests[e['test']['id']]=e['test']
 if e.get('type')=='testDone':done[e['testID']]=e
 if e.get('type')=='error':errors.append(e)
 if e.get('type')=='done':terminal.append(e)
summary={'command':cmd,'exit':code,'seconds':time.time()-start,'freeze_equal':before==after,'manifest_sha256':hashlib.sha256(json.dumps(before,sort_keys=True).encode()).hexdigest(),'starts':len(tests),'testDone':len(done),'visible_pass':sum(e['result']=='success' and not e.get('hidden') and not e.get('skipped') for e in done.values()),'hidden_pass':sum(e['result']=='success' and bool(e.get('hidden')) for e in done.values()),'skips':sum(bool(e.get('skipped')) for e in done.values()),'failed_names':[tests.get(i,{}).get('name',str(i)) for i,e in done.items() if e['result']!='success'],'error_events':len(errors),'unfinished':[v['name'] for i,v in tests.items() if i not in done],'terminal':terminal,'report_sha256':hashlib.sha256((out/(name+'.jsonl')).read_bytes()).hexdigest()}
(out/(name+'-summary.json')).write_text(json.dumps(summary,indent=2)+'\n');print(json.dumps(summary,indent=2))
if before!=after:sys.exit(99)
sys.exit(code)