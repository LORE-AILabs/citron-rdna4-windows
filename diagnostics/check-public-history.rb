#!/usr/bin/env ruby
# Public repository only; submodules have their own upstream history.
require 'open3'
root=File.expand_path('..',__dir__)
def git(root,*args)
  out,status=Open3.capture2('git',*args,chdir:root)
  abort "Git history check failed: #{args.first}" unless status.success?
  out
end
abort 'Full Git history is required for the public history check' if git(root,'rev-parse','--is-shallow-repository').strip=='true'
rows=git(root,'log','--format=%H%x09%ae%x09%ce','HEAD').lines
bad=rows.count do |line|
  _,author,committer=line.chomp.split("\t")
  [author,committer].any? { |email| !email || !email.match?(/\A[^@\s]+@users\.noreply\.github\.com\z/i) }
end
abort "Public history guard failed: #{bad} commit(s) use non-GitHub-noreply email metadata" unless bad.zero?
puts "Public history guard passed: #{rows.size} commit(s); only GitHub noreply metadata"
