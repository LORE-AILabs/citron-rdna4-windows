from pathlib import Path
import json
import struct
import tempfile
import unittest
from analyze import check_audit, compare, metrics, trace_compare, routing_compare

class AuditTest(unittest.TestCase):
    def test_valid_and_negative_controls(self):
        context="reference context: requested=32768 actual=32768 kv=Q8_0\n"
        row={"status":"ok","count":1,"device":"CPU","host_buffer":True,"compute_bytes":4096}
        log=lambda r:context+"issue8-scheduler "+json.dumps(r)+"\n"
        self.assertEqual(check_audit(log(row),32768,1)["scheduler_calls"],1)
        for bad in [{"count":2},{"device":"GPU"},{"host_buffer":False},{"status":"error"},{"compute_bytes":0},{"count":True}]:
            with self.assertRaises(ValueError): check_audit(log(row|bad),32768,1)
        for bad_log in [context,log(row).replace("actual=32768","actual=256"),log(row)+context]:
            with self.assertRaises(ValueError): check_audit(bad_log,32768,1)
        with self.assertRaises(ValueError): check_audit(log(row),32768,2)

class CompareTest(unittest.TestCase):
    def test_flip_ranks(self):
        m=metrics([0,3,2,1],[0,2,3,1],2)
        self.assertEqual((m["cpu_id"],m["gpu_id"]),(1,2))
        self.assertEqual((m["cpu_winner_rank_gpu"],m["gpu_winner_rank_cpu"]),(2,2))
        self.assertEqual(m["pair_gap_change"],-2)
    def test_reports_bad_candidate_and_malformed_data(self):
        with tempfile.TemporaryDirectory() as d:
            a,b,c,dd=[Path(d)/name for name in "abcd"]
            a.write_bytes(struct.pack("<4f",0,3,2,1))
            b.write_bytes(struct.pack("<4f",0,2,3,1))
            dd.write_bytes(a.read_bytes())
            c.write_bytes(struct.pack("<IfIf",2,3,1,2))
            report=compare(a,b,c,4,1,2,dd)
            self.assertEqual(report["mismatches"],[0])
            self.assertEqual(report["grouped_production_mismatches"],[])
            self.assertEqual(report["rows"][0]["dense_gpu_id"],1)
            c.write_bytes(struct.pack("<IfIf",2,3,0,0))
            self.assertEqual(compare(a,b,c,4,1,2)["grouped_production_mismatches"],[0])
            c.write_bytes(struct.pack("<IfIf",2,3,2,2))
            with self.assertRaises(ValueError): compare(a,b,c,4,1,2)
            c.write_bytes(struct.pack("<IfIf",2,3,1,2)+b"x")
            with self.assertRaises(ValueError): compare(a,b,c,4,1,2)
            c.write_bytes(struct.pack("<IfIf",2,3,1,2))
            b.write_bytes(struct.pack("<4f",0,2,float("nan"),1))
            with self.assertRaises(ValueError): compare(a,b,c,4,1,2)
            b.write_bytes(struct.pack("<4f",0,2,3,1)+b"x")
            with self.assertRaises(ValueError): compare(a,b,c,4,1,2)
    def test_routing_counterfactual_input(self):
        with tempfile.TemporaryDirectory() as d:
            a,b=Path(d)/"a",Path(d)/"b"
            row={"position":0,"experts":[1,2,3,4,5,6,7,8],"cutoff_margin":0.039,"quantized_codes":[0]*2048}
            a.write_text(json.dumps(row))
            modified=row["quantized_codes"].copy()
            modified[1122]=1
            b.write_text(json.dumps(row|{"quantized_codes":modified}))
            self.assertEqual(routing_compare(a,b,1)[0]["changed_code_indices"],[1122])
            b.write_text(json.dumps(row|{"quantized_codes":modified[:-1]}))
            with self.assertRaises(ValueError): routing_compare(a,b,1)
    def test_trace(self):
        with tempfile.TemporaryDirectory() as d:
            a,b=Path(d)/"a",Path(d)/"b"
            a.write_bytes(struct.pack("<4f",1,2,3,4))
            b.write_bytes(struct.pack("<4f",1,2,3,5))
            rows=trace_compare(a,b,2,1,2)
            self.assertEqual(rows[0]["different_f32"],0)
            self.assertEqual(rows[1]["different_f32"],1)
            self.assertEqual(rows[1]["layer"],1)

if __name__=="__main__": unittest.main()
