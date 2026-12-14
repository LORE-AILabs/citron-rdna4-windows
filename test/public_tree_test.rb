require 'minitest/autorun'
require_relative '../diagnostics/check-public-tree'
class PublicTreeTest < Minitest::Test
  def test_host_paths_and_private_addresses
    samples=[
      ['/'+'home/'+'example-user/project',:home_path],
      ['/'+'mnt/'+'volume/models/a.gguf',:mounted_volume],
      ['~/'+'models/test.gguf',:user_home_path],
      ['C:'+'\\Users\\example-user\\model',:windows_user_path],
      ['192.'+'168.1.2',:private_ipv4],
      ['10.'+'1.2.3',:private_ipv4],
      ['172.'+'31.0.2',:private_ipv4],
      ['0000:'+ '01:00.0',:pci_address],
      ['/sys/class/drm/card'+'1',:fixed_drm_card]
    ]
    samples.each { |value,rule| assert_includes PublicTree.find(value),[1,rule] }
  end
  def test_portable_values
    assert_empty PublicTree.find("127.0.0.1\n192.0.2.10\n/absolute/path/model.gguf\n$HOME\n/sys/class/drm/cardN\nAMD RX 9070\n")
  end
end
