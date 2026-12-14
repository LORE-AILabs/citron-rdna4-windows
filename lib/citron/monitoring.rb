require 'thread'
require 'json'

module Citron
  # Metrics are independent of the inference mutex and never initialize Vulkan.
  class Monitoring
    CONTENT_TYPE = 'text/plain; version=0.0.4; charset=utf-8'.freeze
    COUNTERS = %i[requests_started requests_completed requests_failed requests_cancelled prompt_tokens cached_tokens output_tokens prompt_seconds decode_seconds draft_rounds draft_proposed draft_accepted].freeze

    def initialize
      @lock = Mutex.new
      @started = clock
      @counts = COUNTERS.to_h { |key| [key,0] }
      @active = @queued = 0
      @last = nil
      @outcome = 'none'
    end

    # Only actual generation attempts count, not rejected JSON or health polls.
    def run(slot)
      entered = false
      @lock.synchronize { @queued += 1 }
      slot.synchronize do
        @lock.synchronize do
          entered = true
          @queued -= 1
          @active += 1
          @counts[:requests_started] += 1
        end
        begin
          result = yield
          record(result.fetch(2))
          result
        rescue Errno::EPIPE, Errno::ECONNRESET, IOError
          outcome(:requests_cancelled,'cancelled')
          raise
        rescue StandardError
          outcome(:requests_failed,'failed')
          raise
        ensure
          @lock.synchronize { @active -= 1 }
        end
      end
    ensure
      @lock.synchronize { @queued -= 1 } unless entered
    end

    def snapshot
      @lock.synchronize do
        @counts.merge(active: @active, queued: @queued, uptime_seconds: clock-@started,
                      last_outcome: @outcome, last_timings: @last)
      end
    end

    def prometheus(graph_ready:)
      stats = snapshot
      lines = []
      COUNTERS.each do |key|
        name = "citron_#{key}_total"
        lines << "# TYPE #{name} counter" << "#{name} #{stats.fetch(key)}"
      end
      gauges = {active_requests: stats[:active], queued_requests: stats[:queued],
                uptime_seconds: stats[:uptime_seconds], graph_ready: graph_ready ? 1 : 0}
      if (last = stats[:last_timings])
        gauges[:last_prefill_tokens_per_second] = last[:prompt_per_second]
        gauges[:last_decode_tokens_per_second] = last[:predicted_per_second]
        acceptance = last.dig(:speculation,:acceptance)
        gauges[:last_draft_acceptance] = acceptance unless acceptance.nil?
      end
      gauges.each do |key,value|
        name = "citron_#{key}"
        lines << "# TYPE #{name} gauge" << "#{name} #{value}"
      end
      lines.join("\n") + "\n"
    end

    private

    def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    def outcome(key,value)
      @lock.synchronize do
        @counts[key] += 1
        @outcome = value
      end
    end

    def record(stats)
      @lock.synchronize do
        @counts[:requests_completed] += 1
        @counts[:prompt_tokens] += stats.fetch(:prompt_n)
        @counts[:cached_tokens] += stats.fetch(:cache_n)
        @counts[:output_tokens] += stats.fetch(:predicted_n)
        @counts[:prompt_seconds] += stats.fetch(:prompt_ms)/1000.0
        @counts[:decode_seconds] += stats.fetch(:predicted_ms)/1000.0
        if (spec = stats[:speculation])
          @counts[:draft_rounds] += spec.fetch(:rounds)
          @counts[:draft_proposed] += spec.fetch(:proposed)
          @counts[:draft_accepted] += spec.fetch(:accepted)
        end
        @last = stats
        @outcome = 'completed'
      end
    end
  end

  module MonitoringRoutes
    HEALTH = %w[/health /healthz /livez /api/health /v1/health].freeze
    STATUS = %w[/status /api/status].freeze
    METRICS = %w[/metrics /api/metrics].freeze
    ROUTES = (HEALTH + STATUS + METRICS + ['/readyz']).freeze

    private

    def monitoring_response(req,res)
      return false unless ROUTES.include?(req.path)
      res['Cache-Control'] = 'no-store'
      unless %w[GET HEAD].include?(req.request_method)
        res['Allow'] = 'GET, HEAD'
        error(res,405,'Use GET')
        return true
      end
      # Lazy graph creation is intentional. Readiness means HTTP accepts work;
      # graph_ready is separate and is not a GPU probe or a VRAM guarantee.
      if HEALTH.include?(req.path)
        res.body = JSON.generate(status:'ok')
      elsif METRICS.include?(req.path)
        if @metrics_enabled
          res['Content-Type'] = Monitoring::CONTENT_TYPE
          res.body = @monitor.prometheus(graph_ready:@cache.graph_ready?)
        else
          error(res,404,'Metrics disabled')
        end
      elsif req.path == '/readyz'
        res.body = JSON.generate(status:'ok',graph_ready:@cache.graph_ready?)
      else
        stats = @monitor.snapshot
        res.body = JSON.generate(status:'ok',model:@name,context_size:@capacity,
          graph_ready:@cache.graph_ready?,busy:stats[:active].positive?,queued_requests:stats[:queued],
          draft_enabled:!!@draft,uptime_seconds:stats[:uptime_seconds],last_outcome:stats[:last_outcome],
          last_timings:stats[:last_timings])
      end
      true
    end
  end

  module ModelIdentity
    private

    def configure_model_name(original,model_alias)
      if model_alias && (!model_alias.is_a?(String) || model_alias.empty? || model_alias.strip!=model_alias || /[[:cntrl:]]/.match?(model_alias))
        raise ArgumentError, '--alias requires a nonempty model name without surrounding whitespace or control characters'
      end
      @name = model_alias || original
      @model_names = [@name,original].uniq.freeze
    end

    def known_model?(name) = @model_names.include?(name)
  end
end
