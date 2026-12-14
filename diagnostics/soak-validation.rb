# Portable validation for physical soak evidence. No GPU or HTTP dependency.
require 'json'
module CitronSoak
  MIB = 1024 * 1024
  COUNTERS = %w[started completed failed cancelled].freeze
  module_function

  def counters(text)
    COUNTERS.to_h do |key|
      matches = text.scan(/^citron_requests_#{key}_total (\d+)\s*$/).flatten
      raise ArgumentError, "missing or duplicate #{key} counter" unless matches.size == 1
      [key, Integer(matches.first, 10)]
    end
  end

  def check(ok, message)
    raise ArgumentError, message unless ok
  end

  def integer(value)
    value.is_a?(Integer) && value >= 0
  end

  def median(values)
    a = values.sort
    (a[(a.size-1)/2] + a[a.size/2]) / 2.0
  end

  def validate(rows)
    samples = rows.select { |r| r['event'] == 'sample' }
    before = rows.select { |r| r['event'] == 'metrics_before' }
    after = rows.select { |r| r['event'] == 'metrics_after' }
    check(before.size == 1 && after.size == 1 && rows.first == before.first && rows.last == after.first,
          'missing or misplaced boundary metrics; legacy evidence is partial')
    check(rows.count { |r| r['event'] == 'client_disconnected' } == 1, 'missing disconnect evidence')
    check(samples.size >= 10, 'insufficient memory samples')
    last = samples.last
    previous_time = 0.0
    samples.each_with_index do |r, i|
      time = r['seconds']
      check(time.is_a?(Numeric) && time.finite? && time > previous_time && time-previous_time <= 120,
            'missing, nonmonotonic or widely spaced samples')
      previous_time = time
      check(r['requests'] == 3*(i+1), 'incomplete request accounting')
      state = r['status'] || {}
      check(state['graph_ready'] == true && state['busy'] == false && state['queued_requests'] == 0 &&
            state['last_outcome'] == 'completed', 'server not idle after sample')
      %w[vram_bytes gtt_bytes rss_kib].each do |key|
        check(integer(r.dig('memory',key)), "missing or invalid #{key} sample")
      end
    end
    check(last['requests'] >= 50 && last['seconds'] >= 1800, 'soak duration/request requirement not met')
    deltas = COUNTERS.to_h do |key|
      a,b = before.first.dig('counters',key),after.first.dig('counters',key)
      check(integer(a) && integer(b) && b >= a, "invalid or reset #{key} counter")
      [key,b-a]
    end
    check(deltas == {'started'=>last['requests']+1,'completed'=>last['requests'],'failed'=>0,'cancelled'=>1},
          'unexpected request/cancellation counters; use exclusive server')
    final = after.first['status'] || {}
    check(final['graph_ready'] == true && final['busy'] == false && final['queued_requests'] == 0 && final['last_outcome'] == 'completed',
          'server not idle after soak')
    trends = {}
    {'vram_bytes'=>[256*MIB,64*MIB], 'gtt_bytes'=>[512*MIB,64*MIB], 'rss_kib'=>[1024*1024,128*1024]}.each do |key,(range_limit,late_limit)|
      values = samples.map { |r| r.fetch('memory').fetch(key) }
      late = values.drop(values.size/2)
      window = [late.size/3,1].max
      range = values.max-values.min
      growth = median(late.last(window))-median(late.first(window))
      check(range <= range_limit, "#{key} variation exceeds limit")
      check(growth <= late_limit, "#{key} late growth exceeds limit")
      trends[key] = {range:range,late_growth:growth}
    end
    {requests:last['requests'],seconds:last['seconds'],samples:samples.size,deltas:deltas,trends:trends}
  end
end
if $PROGRAM_NAME == __FILE__
  begin
    abort 'usage: ruby diagnostics/soak-validation.rb SOAK.jsonl' unless ARGV.size == 1
    rows = File.foreach(ARGV.first).map { |line| JSON.parse(line) }
    puts JSON.pretty_generate(CitronSoak.validate(rows))
  rescue ArgumentError, JSON::ParserError => e
    abort "Soak validation failed: #{e.message}"
  end
end
