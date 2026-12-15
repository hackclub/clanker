# PostHog Logs: exports ONLY the lines written through PostHogLogs (below) over OTLP/HTTP.
# The app's existing Rails.logger output is not touched and is not exported.
# To also export existing logs, forward them with a ::Logger subclass that calls PostHogLogs.info/warn/error
# and attach it with Rails.logger.broadcast_to(...) — deliberately not done here.
#
# Needs the gems opentelemetry-sdk, opentelemetry-logs-sdk and opentelemetry-exporter-otlp-logs.
# Without them, or without POSTHOG_PROJECT_TOKEN, every call is a silent no-op and boot is unaffected.
module PostHogLogs
  SEVERITIES = { debug: 5, info: 9, warn: 13, error: 17 }.freeze

  class << self
    def setup
      return if Rails.env.test?

      token = ENV["POSTHOG_PROJECT_TOKEN"]&.strip
      return if token.nil? || token.empty? # the PostHog initializer already warns about this

      require "opentelemetry/sdk"
      require "opentelemetry-logs-sdk"
      require "opentelemetry/exporter/otlp_logs"

      host = ENV["POSTHOG_HOST"].presence || "https://us.i.posthog.com"
      exporter = OpenTelemetry::Exporter::OTLP::Logs::LogsExporter.new(
        endpoint: "#{host.chomp('/')}/i/v1/logs",
        headers: { "Authorization" => "Bearer #{token}" },
        timeout: 5
      )
      @provider = OpenTelemetry::SDK::Logs::LoggerProvider.new(
        resource: OpenTelemetry::SDK::Resources::Resource.create("service.name" => "clanker", "deployment.environment" => Rails.env.to_s)
      )
      # Batches and sends in a background thread, so emitting never waits on the network.
      @provider.add_log_record_processor(OpenTelemetry::SDK::Logs::Export::BatchLogRecordProcessor.new(exporter))
      @logger = @provider.logger(name: "clanker.posthog_logs")

      at_exit do
        @provider.shutdown(timeout: 5)
      rescue StandardError
        nil
      end
    rescue LoadError => error
      Rails.logger.warn("PostHog log export disabled, OpenTelemetry gems missing: #{error.message}") unless Rails.env.production?
    rescue StandardError => error
      Rails.logger.warn("PostHog log export setup failed: #{error.message}")
      @logger = nil
    end

    # PostHogLogs.info("project shipped", project_id: 1, posthogDistinctId: "42")
    # Never pass secrets, request bodies or personal data in the attributes.
    SEVERITIES.each_key do |level|
      define_method(level) { |message, **attributes| emit(level, message, attributes) }
    end

    private

    def emit(level, message, attributes)
      return unless @logger

      @logger.on_emit(
        timestamp: Time.now,
        severity_text: level.to_s.upcase,
        severity_number: SEVERITIES.fetch(level),
        body: message.to_s,
        attributes: attributes.transform_keys(&:to_s)
      )
    rescue StandardError
      nil # logging must never break a request
    end
  end
end

PostHogLogs.setup
