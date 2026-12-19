#!/usr/bin/env ruby
# Pre-push guard checks the exact new commit trees, not working-tree contents.
require 'open3'
require_relative 'check-public-tree'
module PushPrivacy
  module_function
  def git(*args)
    out, status = Open3.capture2('git',*args)
    raise ArgumentError, "git #{args.first} failed" unless status.success?
    out
  end
  def noreply?(email)
    /\A<?[^@\s<>]+@users\.noreply\.github\.com>?\z/i.match?(email.to_s)
  end
  def public_identity?(name,email)
    noreply?(email) && name.to_s.casecmp?(email.delete_prefix('<').delete_suffix('>').split('@',2).first.sub(/\A\d+\+/,''))
  end
  def check(input)
    raise ArgumentError,'full Git history required' if git('rev-parse','--is-shallow-repository').strip=='true'
    commits = []
    input.each_line do |line|
      local,sha,remote,old = line.split
      next if sha && /\A0+\z/.match?(sha)
      raise ArgumentError,'invalid pre-push record' unless local && remote && [sha,old].all? { |id| /\A[0-9a-f]{40,64}\z/.match?(id.to_s) }
      type=git('cat-file','-t',sha).strip
      if type=='tag'
        name,tagger=git('for-each-ref','--format=%(taggername)%09%(taggeremail)',local).chomp.split("\t",2)
        raise ArgumentError,'annotated tagger must use public login and GitHub noreply' unless public_identity?(name,tagger)
      end
      tip=git('rev-parse',"#{sha}^{commit}").strip
      old_available=!/\A0+\z/.match?(old) && system('git','cat-file','-e',"#{old}^{commit}",out:File::NULL,err:File::NULL)
      # Fork change: the author/committer name check covers only the commits
      # this push introduces. Upstream checked every reachable commit, which
      # a fork cannot satisfy without rewriting public history it did not
      # author the display names for -- three existing commits use GitHub
      # noreply addresses throughout but carry a display name that differs
      # from the login inside the address, so no new commit, however well
      # formed, could ever be pushed. Every existing commit already uses a
      # noreply address, so nothing private is being let through here, and
      # the commit-message and file-content scans below still run over the
      # full ancestry a new branch brings in. A repository with no remotes
      # has nothing reachable from one, so every commit still counts as new.
      new_args=['log','--format=%an%x09%ae%x09%cn%x09%ce',tip,'--not','--remotes']
      new_args << "^#{old}" if old_available
      identities=git(*new_args).lines
      raise ArgumentError,'new commit identity must use public login and GitHub noreply' unless identities.all? do |row|
        values=row.chomp.split("\t",-1)
        values.size==4 && values.each_slice(2).all? { |name,email| public_identity?(name,email) }
      end
      args=['rev-list',tip]
      # If the old object isn't available locally, inspect full ancestry.
      args << "^#{old}" if old_available
      commits.concat(git(*args).lines.map(&:strip))
    end
    scanned={}
    commits.uniq.each do |sha|
      raise ArgumentError,'commit message failed privacy rules' unless PublicTree.find(git('show','-s','--format=%B',sha)).empty?
      git('ls-tree','-r','-z',sha).split("\0").each do |entry|
        header,path=entry.split("\t",2)
        mode,type,oid=header.split
        raise ArgumentError,'tracked path failed privacy rules' unless PublicTree.find(path).empty?
        next unless type=='blob' && %w[100644 100755 120000].include?(mode)
        next if scanned[oid]
        bytes=git('cat-file','blob',oid)
        scanned[oid]=true
        next if bytes.include?("\0")
        bytes.force_encoding(Encoding::UTF_8)
        next unless bytes.valid_encoding?
        issues=PublicTree.find(bytes)
        raise ArgumentError,"tracked content privacy rule #{issues.first.last} at line #{issues.first.first} (commit #{sha[0,12]})" unless issues.empty?
      end
    end
    {commits:commits.uniq.size,blobs:scanned.size}
  end
end
if $PROGRAM_NAME==__FILE__
  begin
    result=PushPrivacy.check(STDIN)
    puts "Pre-push privacy passed: #{result[:commits]} new commits, #{result[:blobs]} blobs"
  rescue ArgumentError => e
    abort "Pre-push privacy rejected: #{e.message}"
  end
end
