module Citron
  # Experimental recovery workaround: long sparse prefill can produce very
  # large queue submissions when every layer group is submitted together.
  # Preserve the recorded physical batch and exact command buffers; split only
  # the queue submissions. No retry of a partially executed stateful batch.
  module LongContextPrefill
    def self.enabled?(capacity, active)
      capacity > 131072 && active.any? { |graph,_,_| graph.host_kv_bytes.positive? }
    end

    def self.serial?(enabled, mode, restore, checkpoint)
      enabled && mode == 1 && restore.nil? && !checkpoint
    end

    def self.submit(chain, head:, position:, compute:)
      raise ArgumentError, 'target chain needs a trunk and head' if chain.size < 2
      count = head ? chain.size : chain.size-1
      count.times do |i|
        status = compute.run_chain([chain.fetch(i)],1,1)
        # run_chain waits for queue idle before the next group. All original
        # inter-group transfer/compute barriers remain in the command buffers.
        compute.check(status,"target serial prefill group=#{i+1}/#{count} mode=1 head=#{head} position=#{position}") unless status.zero?
      end
    end
  end
end
