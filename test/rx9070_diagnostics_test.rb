require 'minitest/autorun'
require 'open3'
require 'rbconfig'
require 'socket'
require 'tmpdir'

class Rx9070DiagnosticsTest < Minitest::Test
  ROOT = File.expand_path('..',__dir__)

  def test_nonexistent_drm_card_is_a_usage_error
    Dir.mktmpdir do |dir|
      _,err,status = Open3.capture3(RbConfig.ruby,File.join(ROOT,'bin/citron-bench'),
                                    'ordinary','--model',__FILE__,'--prompt',__FILE__,
                                    '--vram','--drm-card',File.join(dir,'missing'))
      refute status.success?
      assert_match(/Invalid DRM card directory:/,err)
      refute_match(/Errno::/,err)
    end
  end

  def test_api_smoke_reaches_an_ipv6_loopback_server
    server = TCPServer.new('::1',0)
    worker = Thread.new do
      socket = server.accept
      while (line = socket.gets) && line != "\r\n"; end
      socket.write("HTTP/1.0 503 Service Unavailable\r\nContent-Length: 0\r\n\r\n")
    ensure
      socket&.close
    end
    _,err,status = Open3.capture3(RbConfig.ruby,File.join(ROOT,'diagnostics/rx9070-api-smoke.rb'),
                                  "http://[::1]:#{server.addr[1]}")
    refute status.success?
    assert_match(/models: 503/,err)
  rescue Errno::EAFNOSUPPORT, Errno::EADDRNOTAVAIL
    skip 'IPv6 loopback is not configured'
  ensure
    worker&.kill&.join
    server&.close
  end
end
