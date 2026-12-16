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
      data=data.b unless data.encoding==Encoding::BINARY
      out="\0".b*(p*e)
      copy=lambda do |raw,packed,len|
        src,dst=inverse ? [packed,raw] : [raw,packed]
        out[dst,len]=data.byteslice(src,len)
      end
      e.times do |expert|
        base=expert*p
        n.times do |row|
          j=row%4
          b.times do |block|
            raw=base+(row*b+block)*98
            group=(row/4)*b+block
            copy.call(raw,base+384*g+8*group+2*j,2)
            copy.call(raw+2,base+256*group+64*j,64)
            copy.call(raw+66,base+256*g+128*group+32*j,32)
          end
        end
      end
      out
    end

    def pack(data,k,n,e=1) = convert(data,k,n,e)
    def unpack(data,k,n,e=1) = convert(data,k,n,e,inverse:true)
  end
end
