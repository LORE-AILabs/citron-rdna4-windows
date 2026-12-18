#!/usr/bin/env python3
"""Live loopback ordinary HTTP contract test. No external tools are executed.
Run separately against a freshly built dedicated candidate server."""
import argparse
import json
from urllib.request import build_opener, ProxyHandler, Request
from urllib.parse import urlsplit
import sys

def need(condition,message):
    if not condition: raise ValueError(message)

def message(body):
    choices=body.get("choices")
    need(isinstance(choices,list) and len(choices)==1,"expected one choice")
    c=choices[0]
    need(c.get("finish_reason") in ("stop","length","tool_calls"),"bad finish reason")
    usage=body.get("usage",{})
    need(type(usage.get("completion_tokens")) is int and usage["completion_tokens"]>0,"empty completion")
    m=c.get("message",{})
    need(m.get("role")=="assistant","missing assistant message")
    return m,c["finish_reason"]

def text(body):
    m,finish=message(body)
    s=m.get("content")
    need(isinstance(s,str) and bool(s.strip()),"missing content")
    need("\ufffd" not in s and all(not 0xD800<=ord(c)<=0xDFFF for c in s),"invalid/replaced UTF-8")
    need(not m.get("tool_calls"),"unexpected tool call")
    return s,finish

def validate(case,body):
    if case=="tool":
        m,finish=message(body)
        calls=m.get("tool_calls")
        need(finish=="tool_calls" and isinstance(calls,list) and len(calls)==1,"expected one tool call")
        c=calls[0]; f=c.get("function",{})
        need(c.get("type")=="function" and isinstance(c.get("id"),str) and c["id"],"missing tool call identity")
        args=json.loads(f.get("arguments",""))
        need(f.get("name")=="lookup_inventory" and args=={"sku":"A17"},"wrong tool name/arguments")
        return f["name"],args,finish # generated opaque call ID is not stable
    s,finish=text(body)
    if case=="greedy": need(s.strip()=="CITRON_OK","greedy expected text mismatch")
    if case=="utf8": need(s.strip()=="Café 東京 தமிழ்","UTF-8 expected text mismatch")
    if case=="json": need(json.loads(s)=={"name":"harbor","count":3},"JSON expected value mismatch")
    if case=="stop": need("END_MARKER" not in s and s.strip()=="ALPHA" and finish=="stop","stop sequence mismatch")
    return s,finish

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--base",default="http://127.0.0.1:8083")
    args=p.parse_args()
    base=urlsplit(args.base)
    if base.scheme!="http" or base.hostname not in ("127.0.0.1","::1","localhost") or base.username or base.password or base.path not in ("","/") or base.query or base.fragment:
        p.error("use dedicated loopback HTTP server")
    root=args.base.rstrip("/")
    opener=build_opener(ProxyHandler({}))
    def get(path):
        with opener.open(root+path,timeout=600) as r:
            return json.loads(r.read().decode("utf-8","strict"))
    def post(data):
        q=Request(root+"/v1/chat/completions",data=json.dumps(data).encode(),headers={"Content-Type":"application/json"})
        with opener.open(q,timeout=600) as r:
            return json.loads(r.read().decode("utf-8","strict"))
    try:
        status=get("/api/status")
        need(status.get("draft_enabled") is False and status.get("busy") is False,"server must be idle ordinary candidate")
        models=get("/v1/models")["data"]
        need(len(models)==1,"expected exactly one model")
        name=models[0]["id"]
        cases={
            "greedy":("Reply with exactly CITRON_OK and nothing else.",{}),
            "utf8":("Repeat exactly the following text with no quotes or explanation: Café 東京 தமிழ்",{}),
            "json":('Return only valid JSON with name harbor and integer count 3. No Markdown.',{}),
            "stop":("Write exactly ALPHAEND_MARKEROMEGA with no whitespace or commentary.",{"stop":["END_MARKER"]}),
            "tool":("Call lookup_inventory with sku A17. Do not answer in prose.",{
                "tool_choice":"auto","tools":[{"type":"function","function":{"name":"lookup_inventory","description":"Look up an inventory item by SKU",
                "parameters":{"type":"object","properties":{"sku":{"type":"string"}},"required":["sku"]}}}]}),
        }
        common={"model":name,"reasoning_effort":"off","temperature":0,"seed":42,"max_tokens":128,
                "presence_penalty":0,"repetition_penalty":1,"stream":False}
        failures=[]
        for case,(prompt,extra) in cases.items():
            try:
                data=common|{"messages":[{"role":"user","content":prompt}],"prompt_cache_key":"issue8-"+case}|extra
                results=[validate(case,post(data|{"cache_prompt":reuse})) for reuse in (False,False,True)]
                need(results[0]==results[1]==results[2],"cold/cold/warm content or termination mismatch")
                print(json.dumps({"test":case,"status":"passed","repeats":3}),flush=True)
            except (ValueError,KeyError,TypeError,OSError) as e:
                failures.append(case); print(json.dumps({"test":case,"status":"failed","reason":str(e)}),flush=True)
        try:
            data=common|{"messages":[{"role":"user","content":"Write one imaginative sentence about a floating garden."}],
                         "temperature":0.8,"top_p":0.95,"top_k":20,"max_tokens":64,"prompt_cache_key":"issue8-sampling"}
            same=[validate("sampled",post(data|{"cache_prompt":reuse})) for reuse in (False,False,True)]
            need(same[0]==same[1]==same[2],"same-seed sampled output differs")
            others={validate("sampled",post(data|{"seed":seed,"cache_prompt":False}))[0] for seed in range(43,47)}
            others.add(same[0][0])
            need(len(others)>1,"sampling diversity not observed; investigate, not a distribution test")
            print(json.dumps({"test":"sampled","status":"passed","same_seed_repeats":3,"unique_outputs":len(others)}),flush=True)
        except (ValueError,KeyError,TypeError,OSError) as e:
            failures.append("sampled");print(json.dumps({"test":"sampled","status":"failed","reason":str(e)}),flush=True)
        print(json.dumps({"status":"failed" if failures else "passed","failed":failures,"scope":"selected API semantics and repeatability only"}))
        return 2 if failures else 0
    except (OSError,ValueError,KeyError,TypeError) as e:
        print(f"incomplete: {e}",file=sys.stderr);return 1
if __name__=="__main__": sys.exit(main())
