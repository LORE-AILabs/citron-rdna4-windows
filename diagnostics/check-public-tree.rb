#!/usr/bin/env ruby
# Detect common host-specific paths and private network literals in tracked text.
# It is a guardrail, not a comprehensive secrets scanner or history audit.
require 'open3'

module PublicTree
  RULES = {
    home_path: %r{/(?:home|Users)/[A-Za-z0-9._-]+(?:/|(?=["'\s]))},
    mounted_volume: %r{/(?:mnt|media)/[A-Za-z0-9._-]+/},
    user_home_path: %r{~/(?:tmp|models|code|Downloads|Desktop|Documents)/},
    windows_user_path: /[A-Za-z]:[\\\/]Users[\\\/][^\\\/\s]+/i,
    private_ipv4: /(?<![\d.])(?:10\.\d{1,3}|192\.168|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}(?![\d.])/,
    pci_address: /\b[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]\b/,
    fixed_drm_card: %r{/sys/class/drm/card\d+\b},
    credential_header: /(?:Authorization:\s*Bearer\s+[A-Za-z0-9_.-]{16,}|-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----)/i
  }.freeze
  def self.find(text)
    text.each_line.with_index(1).flat_map do |line,n|
      RULES.filter_map { |name,pattern| [n,name] if pattern.match?(line) }
    end
  end
  def self.scan(root)
    out,status=Open3.capture2('git','ls-files','-z',chdir:root)
    abort 'Unable to enumerate tracked paths' unless status.success?
    count=0
    issues=[]
    out.split("\0").each do |path|
      full=File.join(root,path)
      next if File.symlink?(full) || !File.file?(full)
      count+=1
      contents=File.binread(full)
      next if contents.include?("\0")
      contents.force_encoding(Encoding::UTF_8)
      next unless contents.valid_encoding?
      find(contents).each { |line,rule| issues << [path,line,rule] }
    end
    [count,issues]
  end
end
if $PROGRAM_NAME==__FILE__
  root=File.expand_path('..',__dir__)
  count,issues=PublicTree.scan(root)
  # Do not echo matched values to public CI logs.
  issues.each { |path,line,rule| warn "#{path}:#{line}: #{rule}" }
  abort "Public tree guard failed: #{issues.size} matches" unless issues.empty?
  puts "Public tree guard passed: #{count} tracked files checked"
end
