require 'minitest/autorun'
require 'tmpdir'
require 'open3'
require 'rbconfig'
class PushPrivacyTest < Minitest::Test
  SCRIPT=File.expand_path('../diagnostics/check-push-privacy.rb',__dir__)
  def test_check_exact_commits
    Dir.mktmpdir do |dir|
      git=lambda do |*args|
        out,err,status=Open3.capture3('git',*args,chdir:dir)
        assert status.success?,err
        out.strip
      end
      git.call('init','-q')
      git.call('config','user.name','test')
      git.call('config','user.email','test@users.noreply.github.com')
      File.write(File.join(dir,'sample.txt'),'safe')
      git.call('add','.')
      git.call('commit','-qm','safe')
      good=git.call('rev-parse','HEAD')
      run=lambda do |sha,old|
        Open3.capture3(RbConfig.ruby,SCRIPT,chdir:dir,stdin_data:"refs/heads/main #{sha} refs/heads/main #{old}\n")
      end
      _,err,status=run.call(good,'0'*40)
      assert status.success?,err
      File.write(File.join(dir,'sample.txt'),['/ho','me','/example','/secret'].join)
      git.call('add','.')
      git.call('commit','-qm','bad path')
      bad=git.call('rev-parse','HEAD')
      _,err,status=run.call(bad,good)
      refute status.success?
      assert_match(/privacy rule/,err)
      git.call('reset','--hard',good)
      git.call('config','user.name','Private Test Name')
      git.call('commit','--allow-empty','-qm','bad name')
      _,err,status=run.call(git.call('rev-parse','HEAD'),good)
      refute status.success?
      assert_match(/public login/,err)
      git.call('reset','--hard',good)
      git.call('config','user.name','test')
      git.call('config','user.email','test@example.invalid')
      git.call('commit','--allow-empty','-qm','bad metadata')
      _,err,status=run.call(git.call('rev-parse','HEAD'),good)
      refute status.success?
      assert_match(/noreply/,err)
    end
  end
end
