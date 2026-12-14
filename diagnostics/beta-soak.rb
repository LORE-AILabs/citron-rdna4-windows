#!/usr/bin/env ruby
# Physical server soak, not a release approval. Synthetic prompts only.
require 'net/http'
require 'json'
require 'uri'
require 'time'
require_relative 'soak-validation'
base=URI(ARGV.fetch(0))
pid=Integer(ARGV.fetch(1))
drm=ARGV.fetch(2)
abort 'local HTTP only' unless base.scheme=='http' && %w[127.0.0.1 localhost ::1].include?(base.hostname)
abort 'invalid PID' unless pid>0
def client(base)
  Net::HTTP.new(base.hostname,base.port,nil).tap { |h| h.open_timeout=10; h.read_timeout=600 }
end
def json_get(base,path)
  response=client(base).get(path)
  abort "#{path}: #{response.code}" unless response.code=='200'
  JSON.parse(response.body)
end
def complete(base,body)
  response=client(base).post('/v1/chat/completions',JSON.generate(body),{'Content-Type'=>'application/json'})
  abort "completion HTTP #{response.code}" unless response.code=='200'
  result=JSON.parse(response.body)
  abort 'empty completion' unless result.fetch('usage').fetch('completion_tokens')>0
  result
end
def memory(pid,drm)
  rss=File.read("/proc/#{pid}/status")[/^VmRSS:\s+(\d+)/,1]
  abort 'server RSS unavailable' unless rss
  {rss_kib:rss.to_i, vram_bytes:Integer(File.read("#{drm}/device/mem_info_vram_used")),
    gtt_bytes:Integer(File.read("#{drm}/device/mem_info_gtt_used"))}
end
def metrics(base)
  response=client(base).get('/metrics')
  abort "metrics HTTP #{response.code}" unless response.code=='200'
  CitronSoak.counters(response.body)
end
name=json_get(base,'/v1/models').fetch('data').first.fetch('id')
payload={model:name,reasoning_effort:'off',temperature:0,seed:42,max_tokens:64,
         presence_penalty:0,repetition_penalty:1}
initial=json_get(base,'/api/status')
abort 'server must be idle and warmed before soak' unless initial['graph_ready']==true && initial['busy']==false && initial['queued_requests']==0
puts JSON.generate(event:'metrics_before',counters:metrics(base))
class IntentionalDisconnect < StandardError; end
request=Net::HTTP::Post.new('/v1/chat/completions',{'Content-Type'=>'application/json'})
request.body=JSON.generate(payload.merge(messages:[{role:'user',content:'Write a long numbered list of 1000 distinct synthetic identifiers.'}],max_tokens:4096,stream:true))
begin
  client(base).start do |h|
    h.request(request) do |res|
      abort "cancel request HTTP #{res.code}" unless res.code=='200'
      res.read_body { |chunk| raise IntentionalDisconnect if chunk.include?('data:') }
    end
  end
  abort 'No SSE frame observed before cancellation'
rescue IntentionalDisconnect
  puts JSON.generate(event:'client_disconnected',time:Time.now.utc.iso8601)
end
started=Process.clock_gettime(Process::CLOCK_MONOTONIC)
count=0
loop do
  key="beta-soak-#{count%2}"
  prompt="Return a short Python function named add_#{count%5} that adds two integers."
  data=payload.merge(messages:[{role:'user',content:prompt}],prompt_cache_key:key)
  cold=complete(base,data.merge(cache_prompt:false))
  warm=complete(base,data.merge(cache_prompt:true))
  abort 'greedy cold/warm mismatch' unless cold.dig('choices',0,'message')==warm.dig('choices',0,'message')
  complete(base,data.merge(temperature:0.7,seed:count+1))
  state=json_get(base,'/api/status')
  abort 'server not idle or healthy' unless state['graph_ready']==true && state['busy']==false && state['last_outcome']=='completed'
  count+=3
  elapsed=Process.clock_gettime(Process::CLOCK_MONOTONIC)-started
  puts JSON.generate(event:'sample',requests:count,seconds:elapsed.round(2),memory:memory(pid,drm),status:state)
  STDOUT.flush
  break if count>=50 && elapsed>=1800
end
puts JSON.generate(event:'soak_requests_passed',requests:count,elapsed_seconds:Process.clock_gettime(Process::CLOCK_MONOTONIC)-started)
puts JSON.generate(event:'metrics_after',counters:metrics(base),status:json_get(base,'/api/status'))
# The acceptance driver validates counters, sample coverage and memory trend.
