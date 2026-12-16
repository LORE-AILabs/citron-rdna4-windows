# Independent byte-preserving reference for MP00-E, not production loading.
module Citron
  module IQ3SoA
    module_function
    def geometry(k,n,e)
      raise ArgumentError, 'invalid IQ3 geometry' unless [k,n,e].all? { |v| v.is_a?(Integer) && v.positive? } && k%256==0 && n%4==0
      b=k/256; g=n/4*b; p=g*392
      raise RangeError, 'diagnostic payload exceeds 256 MiB' if p*e>256*1024**2
      [b,g,p]
    end

    def aligned?(k,n,e)
      geometry(k,n,e).last%128==0
    end

    def convert(data,k,n,e,inverse: false)
      b,g,p=geometry(k,n,e)
      raise ArgumentError, 'invalid IQ3 byte length' unless data.is_a?(String) && data.bytesize==p*e
      out="\0".b*(p*e)
      copy=lambda do |raw,packed,len|
        src,dst=inverse ? [packed,raw] : [raw,packed]
        out[dst,len]=data.byteslice(src,len)
      end
      e.times do |expert|
        base=expert*p
        n.times do |row|
          b.times do |block|
            raw=base+(row*b+block)*98
            group=(row/4)*b+block
            copy.call(raw,base+384*g+8*group+2*(row%4),2)
            8.times do |s|
              lane=8*(row%4)+s
              copy.call(raw+2+8*s,base+256*group+8*lane,8)
              copy.call(raw+66+4*s,base+256*g+128*group+4*lane,4)
            end
          end
        end
      end
      out
    end

    def pack(data,k,n,e=1) = convert(data,k,n,e)
    def unpack(data,k,n,e=1) = convert(data,k,n,e,inverse:true)
  end
end
