#!/usr/bin/env ruby
require 'json'
require 'net/http'
require 'uri'
base = URI(ARGV.fetch(0,'http://127.0.0.1:8083'))
abort 'local HTTP only' unless base.scheme=='http' && %w[127.0.0.1 localhost ::1].include?(base.hostname)
http = Net::HTTP.new(base.hostname,base.port,nil)
http.open_timeout = 10
http.read_timeout = 600
def check(ok,message)
  abort message unless ok
end
def get(http,path)
  res=http.get(path)
  check(res.code=='200',"GET #{path}: #{res.code}")
  JSON.parse(res.body)
end
def post(http,data)
  http.post('/v1/chat/completions',JSON.generate(data),{'Content-Type'=>'application/json'})
end
%w[/health /api/health /readyz /api/status /status /v1/models].each { |path| get(http,path) }
models=get(http,'/v1/models').fetch('data')
check(models.length==1,'expected one model')
name=models.first.fetch('id')
check(name=='qwen4-35b-a3b-rdna4','unexpected model alias (use beta launcher)')
before=get(http,'/api/status')
data={model:name,messages:[{role:'user',content:'Reply with a short greeting.'}],max_tokens:16,temperature:0,reasoning_effort:'off'}
bad=post(http,data.merge(model:'not-a-model'))
check(bad.code=='404','unknown model not rejected')
bad=http.post('/v1/chat/completions','{',{'Content-Type'=>'application/json'})
check(bad.code=='400','malformed JSON not rejected')
good=post(http,data)
check(good.code=='200',"completion #{good.code}")
body=JSON.parse(good.body)
check(body['model']==name,'alias mismatch')
check(body.fetch('usage').fetch('completion_tokens')>0,'empty generation')
sse=post(http,data.merge(stream:true,stream_options:{include_usage:true}))
check(sse.code=='200' && sse.body.include?('data: [DONE]'),'SSE completion missing')
after=get(http,'/api/status')
check(after['graph_ready']==true && after['busy']==false,'graph/status mismatch')
check(after['last_outcome']=='completed','missing success outcome')
metrics=http.get('/metrics')
check(metrics.code=='200' && metrics.body.match?(/^citron_requests_completed_total [1-9][0-9]*$/),'missing completed metric')
head=http.head('/metrics')
check(head.code=='200' && head.body.to_s.empty?,'HEAD metrics failed')
puts JSON.pretty_generate(status:'passed',model:name,before:before,after:after)
