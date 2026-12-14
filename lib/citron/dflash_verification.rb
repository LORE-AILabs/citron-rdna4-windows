require_relative 'sampling'

module Citron
  module DFlashVerification
    def self.mode(env = ENV)
      value = env.fetch('CITRON_DFLASH_VERIFY', 'block')
      raise ArgumentError, 'CITRON_DFLASH_VERIFY must be block or scalar' unless %w[block scalar].include?(value)
      value
    end

    # Ask for a target distribution only when the preceding proposals have
    # been accepted. Block and sequential controls use identical sampling.
    def self.accept(proposals, sampling, rng)
      proposals.each_with_index do |(id,q),i|
        p = sampling.target(yield i)
        if rng.rand*q.fetch(id)<p.fetch(id,0.0)
          sampling = sampling.after_token(id)
          next
        end
        residual = {}
        p.each { |token,v| residual[token] = [0.0,v-q.fetch(token,0.0)].max }
        return [i,Sampling.draw(residual,rng),sampling]
      end
      [proposals.size,sampling.sample(yield(proposals.size),rng),sampling]
    end

    # Reference control: advance only the anchor and already accepted tokens.
    # Copy each scalar feature tap into the drafter before the next step
    # overwrites it. No rejected suffix is evaluated or committed.
    def self.scalar(target, draft, anchor, proposals, sampling, rng)
      pos = target.position
      block = [anchor]+proposals.map(&:first)
      accept(proposals,sampling,rng) do |i|
        row = target.step(block.fetch(i))
        draft.inject(pos+i,1)
        row
      end
    end
  end
end
