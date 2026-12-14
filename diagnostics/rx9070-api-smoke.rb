#!/usr/bin/env ruby
require 'net/http'
require 'json'
require 'uri'

base = URI(ARGV.fetch(0,'http://127.0.0.1:8083'))
host = base.hostname
abort 'Use a local HTTP server URL' unless base.scheme=='http' && %w[127.0.0.1 localhost ::1].include?(host)
http = Net::HTTP.new(host,base.port,nil)
http.open_timeout = 10
http.read_timeout = 600
get = http.get('/v1/models')
abort "models: #{get.code}" unless get.is_a?(Net::HTTPSuccess)
model = JSON.parse(get.body).fetch('data').first.fetch('id')
data = {model:model,messages:[{role:'user',content:'Return a Python function that adds two integers.'}],
        reasoning_effort:'off',temperature:0,seed:42,max_tokens:32,presence_penalty:0,repetition_penalty:1,
        prompt_cache_key:'rx9070-smoke-A'}
post = lambda do |body|
  r = http.post('/v1/chat/completions',JSON.generate(body),{'Content-Type'=>'application/json'})
  abort "completion: #{r.code} #{r.body[0,400]}" unless r.is_a?(Net::HTTPSuccess)
  r.body
end
cold = JSON.parse(post.call(data.merge(cache_prompt:false)))
warm = JSON.parse(post.call(data.merge(cache_prompt:true)))
other = JSON.parse(post.call(data.merge(prompt_cache_key:'rx9070-smoke-B')))
message = ->(result) { result.fetch('choices').first.fetch('message') }
abort 'Greedy cache/session parity failed' unless [warm,other].all? { |r| message.call(r)==message.call(cold) }
frames = post.call(data.merge(stream:true,stream_options:{include_usage:true})).lines.filter_map do |line|
  line.delete_prefix('data: ').strip if line.start_with?('data: ')
end
abort 'Missing SSE DONE' unless frames.pop=='[DONE]'
events = frames.map { |line| JSON.parse(line) }
text = events.filter_map { |e| e.dig('choices',0,'delta','content') }.join
abort 'Streaming parity failed' unless text==message.call(cold).fetch('content')
abort 'Missing usage' unless events.any? { |e| e['usage'] }
edit = data.merge(messages:[{role:'user',content:'Return a Python function that multiplies two integers.'}])
edit_warm=JSON.parse(post.call(edit.merge(cache_prompt:true)))
edit_cold=JSON.parse(post.call(edit.merge(cache_prompt:false)))
abort 'Edited prompt cache parity failed' unless message.call(edit_warm)==message.call(edit_cold)
rewind=JSON.parse(post.call(data.merge(cache_prompt:true)))
abort 'Rewind cache parity failed' unless message.call(rewind)==message.call(cold)
puts JSON.pretty_generate(cold: cold['timings'], warm: warm['timings'], other: other['timings'],status:'passed')
