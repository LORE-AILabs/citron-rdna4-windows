#!/usr/bin/env ruby
# Explicit candidate launcher; not ordinary beta policy.
require 'optparse'
require 'open3'
require_relative '../../lib/citron/dflash_candidate'
p=Citron::DFlashCandidate
opts={model:ENV['CITRON_MODEL'],draft:ENV['CITRON_DRAFT'],gpu:nil,context:65536,port:8083}
OptionParser.new do |o|
  o.banner='Usage: serve-dflash2-candidate.rb --model FILE --draft FILE [--gpu INDEX] [--context N] [--port N]'
  %i[model draft].each { |key| o.on("--#{key} PATH") { |v| opts[key]=v } }
  %i[gpu context port].each { |key| o.on("--#{key} N",Integer) { |v| opts[key]=v } }
end.parse!
abort 'provide readable model and draft files' unless ARGV.empty? && %i[model draft].all? { |k| opts[k] && File.file?(opts[k]) && File.readable?(opts[k]) }
opts[:gpu]=Integer(ENV['CITRON_GPU'],10) if opts[:gpu].nil? && ENV['CITRON_GPU']
summary,_err,status=Open3.capture3('vulkaninfo','--summary')
abort 'vulkaninfo failed; inspect the Vulkan installation' unless status.success?
opts[:gpu]=p.select_gpu(p.devices(summary),opts[:gpu])
args=p.cli('pf08',**opts)
root=File.expand_path('../..',__dir__)
# Do not expose non-loopback HTTP or inherit experimental override flags.
warn 'Starting explicit EX05 DFlash2 + PF08 candidate; not yet supported beta'
exec(p.environment('pf08'),File.join(root,'bin/citron'),*args)
