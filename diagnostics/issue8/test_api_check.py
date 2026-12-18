import importlib.util
from pathlib import Path
import unittest

spec=importlib.util.spec_from_file_location("api_check",Path(__file__).with_name("api-check.py"))
api=importlib.util.module_from_spec(spec)
spec.loader.exec_module(api)

def body(content="",finish="stop",calls=None):
    message={"role":"assistant","content":content}
    if calls is not None: message["tool_calls"]=calls
    return {"choices":[{"message":message,"finish_reason":finish}],"usage":{"completion_tokens":1}}

class TestAPI(unittest.TestCase):
    def test_expected_values(self):
        for case,value in [("greedy","CITRON_OK"),("utf8","Café 東京 தமிழ்"),("json",'{"name":"harbor","count":3}'),("stop","ALPHA")]:
            self.assertEqual(api.validate(case,body(value))[0],value)
        for case,value in [("greedy","wrong"),("utf8","Café �"),("json",'{"name":"harbor","count":4}'),("stop","ALPHAEND_MARKER")]:
            with self.assertRaises(ValueError): api.validate(case,body(value))
    def test_tool_id_excluded_but_arguments_strict(self):
        call={"type":"function","id":"call_a","function":{"name":"lookup_inventory","arguments":'{"sku":"A17"}'}}
        one=api.validate("tool",body(None,"tool_calls",[call]))
        two=api.validate("tool",body(None,"tool_calls",[call|{"id":"call_b"}]))
        self.assertEqual(one,two)
        with self.assertRaises(ValueError): api.validate("tool",body(None,"stop",[call]))
        with self.assertRaises(ValueError): api.validate("tool",body(None,"tool_calls",[call|{"id":""}]))

if __name__=="__main__": unittest.main()
