#!/usr/bin/env ruby
# Run against a dedicated local llama-swap instance with the supplied config.
require 'json'
require 'net/http'
require 'uri'
require 'open3'

base=URI(ARGV.fetch(0,'http://127.0.0.1:8090'))
proxy_pid=Integer(ARGV.fetch(1))
abort 'local HTTP only' unless base.scheme=='http' && %w[127.0.0.1 localhost ::1].include?(base.hostname)
abort 'invalid proxy PID' unless proxy_pid>0 && File.directory?("/proc/#{proxy_pid}")
root=File.expand_path('..',__dir__)
engine=File.join(root,'bin/citron')

def request(base,path,data=nil)
  http=Net::HTTP.new(base.hostname,base.port,nil)
  http.open_timeout=10
  http.read_timeout=600
  res=data ? http.post(path,JSON.generate(data),{'Content-Type'=>'application/json'}) : http.get(path)
  abort "#{path}: HTTP #{res.code}" unless res.code=='200'
  JSON.parse(res.body)
end

def backends(proxy_pid,engine)
  out,status=Open3.capture2('ps','-eo','pid=,ppid=')
  abort 'Cannot enumerate proxy process tree' unless status.success?
  children=Hash.new { |h,k| h[k]=[] }
  out.each_line { |line| p,pp=line.split.map(&:to_i); children[pp]<<p if p && pp }
  queue=children[proxy_pid].dup
  found=[]
  until queue.empty?
    pid=queue.shift
    queue.concat(children[pid])
    begin
      args=File.binread("/proc/#{pid}/cmdline").split("\0")
      next unless args.include?(engine)
      idx=args.index('--listen')
      next unless idx && args[idx+1]&.match?(/\A127\.0\.0\.1:[0-9]+\z/)
      found << [pid,args[idx+1]]
    rescue Errno::ENOENT, Errno::ESRCH
      next
    end
  end
  found
end

previous=nil
first=nil
[16384,32768,65536,16384].each do |context|
  key="citron-rx9070-#{context/1024}k"
  data={model:key,messages:[{role:'user',content:'Explain binary search in one sentence.'}],
        max_tokens:32,reasoning_effort:'off',temperature:0,seed:42,presence_penalty:0,repetition_penalty:1}
  response=request(base,'/v1/chat/completions',data)
  abort 'empty generation' unless response.fetch('usage').fetch('completion_tokens')>0
  message=response.fetch('choices').first.fetch('message')
  abort 'empty completion message' if message.fetch('content','').to_s.strip.empty?
  candidates=[]
  30.times do
    candidates=backends(proxy_pid,engine)
    break if candidates.size==1 && candidates.first.first!=previous && (!previous || !File.exist?("/proc/#{previous}"))
    sleep 1
  end
  abort 'exclusive backend switch not established' unless candidates.size==1 && candidates.first.first!=previous && (!previous || !File.exist?("/proc/#{previous}"))
  pid,endpoint=candidates.first
  state=request(URI("http://#{endpoint}"),'/api/status')
  abort 'incorrect backend context or status' unless state['context_size']==context && state['graph_ready']==true && state['draft_enabled']==false && state['busy']==false && state['queued_requests']==0 && state['last_outcome']=='completed'
  first=message if first.nil?
  abort 'return to 16K changed deterministic output' if context==16384 && previous && first!=message
  previous=pid
  puts JSON.generate(profile:key,context_size:context,exclusive:true,draft_enabled:false,completion_tokens:response.fetch('usage').fetch('completion_tokens'))
end
puts JSON.generate(status:'passed',switches:3)
