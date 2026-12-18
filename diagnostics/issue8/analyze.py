#!/usr/bin/env python3
"""Compare full little-endian FP32 logits and exact production candidate pairs.
A mismatch is evidence, not a verdict. No tolerance-based top-1 waiver."""
import argparse
import heapq
import json
import math
from pathlib import Path
import re
import struct
import sys

PREFIX = "issue8-scheduler "
CONTEXT = re.compile(r"reference context: requested=(\d+) actual=(\d+) kv=Q8_0")

def check_audit(log, capacity, minimum_calls):
    rows = [json.loads(line[len(PREFIX):]) for line in log.splitlines() if line.startswith(PREFIX)]
    contexts = CONTEXT.findall(log)
    if contexts != [(str(capacity), str(capacity))]:
        raise ValueError(f"missing/mismatched reference context: {contexts}")
    if minimum_calls <= 0 or len(rows) < minimum_calls:
        raise ValueError(f"insufficient actual scheduler calls: {len(rows)} < {minimum_calls}")
    for row in rows:
        if (row.get("status") != "ok" or type(row.get("count")) is not int or row["count"] != 1
                or row.get("device") != "CPU" or row.get("host_buffer") is not True
                or type(row.get("compute_bytes")) is not int or row["compute_bytes"] <= 0):
            raise ValueError(f"non-CPU or invalid scheduler evidence: {row}")
    return {"scheduler_calls": len(rows), "capacity": capacity, "status": "CPU_ONLY_SCHEDULER"}

def vectors(path, width, count):
    with Path(path).open("rb") as f:
        for pos in range(count):
            raw = f.read(width*4)
            if len(raw) != width*4:
                raise ValueError(f"{path}: truncated row {pos}")
            row = struct.unpack(f"<{width}f", raw)
            if not all(map(math.isfinite, row)):
                raise ValueError(f"{path}: nonfinite row {pos}")
            yield row
        if f.read(1):
            raise ValueError(f"{path}: extra bytes")

def candidate_rows(path, count, k, vocab):
    with Path(path).open("rb") as f:
        for pos in range(count):
            raw = f.read(k*8)
            if len(raw) != k*8:
                raise ValueError(f"candidate row {pos} truncated")
            pairs = list(struct.iter_unpack("<If", raw))
            if len({i for i,_ in pairs}) != k or any(i>=vocab or not math.isfinite(v) for i,v in pairs):
                raise ValueError(f"candidate row {pos} invalid")
            yield pairs
        if f.read(1):
            raise ValueError("extra candidate bytes")

def top(row,k):
    return heapq.nsmallest(k, range(len(row)), key=lambda i: (-row[i],i))

def rank(row,i):
    return 1+sum(v>row[i] or (v==row[i] and j<i) for j,v in enumerate(row))

def metrics(a,b,k):
    left,right=top(a,k),top(b,k)
    i,j=left[0],right[0]
    diff=[x-y for x,y in zip(a,b)]
    norm=math.sqrt(math.fsum(x*x for x in a))
    return {"cpu_id":i,"gpu_id":j,"top1_equal":i==j,"cpu_margin":a[i]-a[left[1]],
            "gpu_margin":b[j]-b[right[1]],"cpu_winner_rank_gpu":rank(b,i),
            "gpu_winner_rank_cpu":rank(a,j),"top_k_overlap":len(set(left)&set(right)),
            "cpu_scores_at_winners":[a[i],a[j]],"gpu_scores_at_winners":[b[i],b[j]],
            "cpu_pair_gap":a[i]-a[j],"gpu_pair_gap":b[i]-b[j],
            "pair_gap_change":(b[i]-b[j])-(a[i]-a[j]),
            "relative_l2":math.sqrt(math.fsum(x*x for x in diff))/norm if norm else None,
            "max_abs":max(map(abs,diff)), "cpu_top":left,"gpu_top":right}

def same_f32(a,b):
    return struct.pack("<f",a)==struct.pack("<f",b)

def verify_candidates(row,pairs,k):
    expected=top(row,k)
    observed=sorted(pairs,key=lambda pair:(-pair[1],pair[0]))
    return ([i for i,_ in observed]==expected and
            all(same_f32(v,row[i]) for i,v in observed))

def compare(cpu,gpu,production,vocab,count,k=20,dense=None):
    if not 2<=k<=vocab or count<=0:
        raise ValueError("invalid geometry")
    gen=[vectors(cpu,vocab,count),vectors(gpu,vocab,count),candidate_rows(production,count,k,vocab)]
    if dense is not None:
        gen.append(vectors(dense,vocab,count))
    rows=[]
    for pos,(a,b,p,*d) in enumerate(zip(*gen,strict=True)):
        m=metrics(a,b,k)
        m.update(position=pos,production_candidates_exact=verify_candidates(b,p,k))
        if d:
            dense_m=metrics(d[0],b,k)
            m.update(dense_gpu_id=dense_m["cpu_id"],dense_sparse_top1_equal=dense_m["top1_equal"],
                     dense_sparse_relative_l2=dense_m["relative_l2"],dense_sparse_max_abs=dense_m["max_abs"])
        rows.append(m)
    # Iterators must be exhausted so trailing bytes are checked even on the first file.
    if len(rows)!=count:
        raise ValueError("unexpected position count")
    return {"status":"INVESTIGATE" if any(not r["top1_equal"] for r in rows) else "TOP1_MATCH_SELECTED_FIXTURE",
            "positions":count,"mismatches":[r["position"] for r in rows if not r["top1_equal"]],
            "grouped_production_mismatches":[r["position"] for r in rows if not r["production_candidates_exact"]],
            "rows":rows}

def trace_compare(left,right,layers,count,width):
    out=[]
    for row,(a,b) in enumerate(zip(vectors(left,width,layers*count),vectors(right,width,layers*count),strict=True)):
        diff=[x-y for x,y in zip(a,b)]
        norm=math.sqrt(math.fsum(x*x for x in a))
        out.append({"layer":row//count,"position":row%count,"max_abs":max(map(abs,diff)),
                    "relative_l2":math.sqrt(math.fsum(x*x for x in diff))/norm if norm else None,
                    "different_f32":sum(not same_f32(x,y) for x,y in zip(a,b))})
    return out

def routing_compare(left,right,count):
    def load(path):
        rows=[json.loads(line) for line in Path(path).read_text().splitlines() if line]
        if len(rows)!=count or [r.get("position") for r in rows]!=list(range(count)):
            raise ValueError("invalid routing row positions")
        return rows
    out=[]
    for a,b in zip(load(left),load(right),strict=True):
        x,y=a["quantized_codes"],b["quantized_codes"]
        if len(x)!=2048 or len(y)!=2048 or any(type(v) is not int or not -128<=v<=127 for v in x+y):
            raise ValueError("invalid routing quantized codes")
        out.append({"position":a["position"],"experts_equal":a["experts"]==b["experts"],
                    "cutoff_margins":[a["cutoff_margin"],b["cutoff_margin"]],
                    "changed_codes":sum(i!=j for i,j in zip(x,y)),
                    "changed_code_indices":[n for n,(i,j) in enumerate(zip(x,y)) if i!=j]})
    return out

def main():
    p=argparse.ArgumentParser(description=__doc__)
    sub=p.add_subparsers(dest="mode",required=True)
    a=sub.add_parser("audit")
    a.add_argument("log",type=Path); a.add_argument("--capacity",type=int,required=True); a.add_argument("--calls",type=int,required=True)
    c=sub.add_parser("compare")
    for arg in ("cpu","gpu","production"): c.add_argument(arg,type=Path)
    c.add_argument("--dense",type=Path); c.add_argument("--vocab",type=int,required=True)
    c.add_argument("--positions",type=int,required=True); c.add_argument("--top-k",type=int,default=20)
    t=sub.add_parser("trace")
    t.add_argument("left",type=Path); t.add_argument("right",type=Path)
    t.add_argument("--positions",type=int,required=True); t.add_argument("--layers",type=int,required=True); t.add_argument("--width",type=int,required=True)
    args=p.parse_args()
    try:
        if args.mode=="audit":
            result=check_audit(args.log.read_text(errors="replace"),args.capacity,args.calls)
        elif args.mode=="compare":
            result=compare(args.cpu,args.gpu,args.production,args.vocab,args.positions,args.top_k,args.dense)
        else:
            if min(args.layers,args.positions,args.width)<=0: raise ValueError("invalid trace geometry")
            result=trace_compare(args.left,args.right,args.layers,args.positions,args.width)
        print(json.dumps(result,indent=2,allow_nan=False))
        if args.mode=="compare" and (result["mismatches"] or result["grouped_production_mismatches"]):
            return 2  # numerical mismatch, report is still complete
        return 0
    except (OSError,ValueError,TypeError,struct.error) as e:
        print(f"issue8: {e}",file=sys.stderr); return 1
if __name__=="__main__":
    sys.exit(main())
