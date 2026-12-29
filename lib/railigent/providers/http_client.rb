# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"
require "uri"

module Railigent
  module Providers
    # Stdlib Net::HTTP wrapper providing timeouts, retries with exponential backoff,
    # structured error mapping, secret redaction, and streaming line support.
    class HTTPClient
      RETRYABLE_STATUSES = [408, 429, 500, 502, 503, 504].freeze
      RETRYABLE_EXCEPTIONS = [
        Errno::ECONNREFUSED,
        Errno::ECONNRESET,
        Errno::EHOSTUNREACH,
        Errno::ETIMEDOUT,
        EOFError,
        IOError,
        Net::OpenTimeout,
        Net::ReadTimeout,
        SocketError
      ].freeze

      attr_reader :base_url, :provider, :timeout, :open_timeout, :max_retries, :retry_base_delay

      def initialize(base_url:, provider:, timeout: nil, open_timeout: nil, max_retries: nil, retry_base_delay: nil)
        @base_url = base_url.to_s.sub(%r{/+\z}, "")
        @provider = provider
        config = Railigent.configuration
        @timeout = timeout || config.timeout
        @open_timeout = open_timeout || config.open_timeout
        @max_retries = max_retries.nil? ? config.max_retries : max_retries
        @retry_base_delay = retry_base_delay.nil? ? config.retry_base_delay : retry_base_delay
      end

      # Sends a JSON POST request and returns the parsed JSON body.
      def post_json(path:, body:, headers: {})
        with_retries do
          uri = build_uri(path)
          request = build_post_request(uri, body, headers)
          response = execute_request(uri, request)
          handle_response_status!(response)
          parse_json(response.body)
        end
      end

      # Sends a JSON POST request and yields each complete line from the streaming body.
      def post_stream(path:, body:, headers: {}, &on_line)
        raise ArgumentError, "post_stream requires a block" unless block_given?

        with_retries do
          uri = build_uri(path)
          request = build_post_request(uri, body, headers)

          start_http(uri) do |http|
            http.request(request) do |response|
              handle_response_status!(response)

              buffer = +""
              response.read_body do |chunk|
                buffer << chunk
                while (newline_index = buffer.index("\n"))
                  line = buffer.slice!(0..newline_index)
                  on_line.call(line.chomp)
                end
              end
              on_line.call(buffer.chomp) unless buffer.empty?
            end
          end
        end
      end

      private

      def build_uri(path)
        full = path.start_with?("http://", "https://") ? path : "#{@base_url}#{path.start_with?("/") ? path : "/#{path}"}"
        URI.parse(full)
      rescue URI::InvalidURIError => e
        raise ConfigurationError, "Invalid URL for provider #{@provider}: #{e.message}"
      end

      def build_post_request(uri, body, headers)
        request = Net::HTTP::Post.new(uri.request_uri)
        request["Content-Type"] = "application/json"
        request["Accept"] = "application/json"
        request["User-Agent"] = "railigent/#{Railigent::VERSION}"
        headers.each { |k, v| request[k.to_s] = v.to_s unless v.nil? }
        request.body = JSON.generate(body)
        request
      end

      def start_http(uri, &block)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = (uri.scheme == "https")
        http.open_timeout = @open_timeout
        http.read_timeout = @timeout
        http.write_timeout = @timeout if http.respond_to?(:write_timeout=)
        http.start(&block)
      end

      def execute_request(uri, request)
        start_http(uri) { |http| http.request(request) }
      end

      def with_retries
        attempt = 0
        begin
          attempt += 1
          yield
        rescue RateLimitError => e
          raise if attempt > @max_retries + 1

          sleep_for(e.retry_after || backoff_delay(attempt))
          retry
        rescue ProviderError => e
          raise unless e.status && RETRYABLE_STATUSES.include?(e.status) && attempt <= @max_retries

          sleep_for(backoff_delay(attempt))
          retry
        rescue Net::OpenTimeout, Net::ReadTimeout => e
          if attempt <= @max_retries
            sleep_for(backoff_delay(attempt))
            retry
          end
          raise TimeoutError.new("Request to #{@provider} timed out: #{e.message}", provider: @provider)
        rescue *RETRYABLE_EXCEPTIONS => e
          if attempt <= @max_retries
            sleep_for(backoff_delay(attempt))
            retry
          end
          raise NetworkError.new("Network error communicating with #{@provider}: #{e.message}", provider: @provider)
        end
      end

      def backoff_delay(attempt)
        base = @retry_base_delay.to_f * (2**(attempt - 1))
        jitter = base * rand * 0.25
        base + jitter
      end

      def sleep_for(seconds)
        sleep(seconds) if seconds.positive?
      end

      def handle_response_status!(response)
        status = response.code.to_i
        return if status >= 200 && status < 300

        body = response.body.to_s
        message = extract_error_message(body, status)

        case status
        when 401, 403
          raise AuthenticationError.new(
            "Authentication failed for provider #{@provider} (HTTP #{status}): #{message}",
            provider: @provider,
            status: status,
            response_body: truncate_body(body)
          )
        when 429
          retry_after = parse_retry_after(response["Retry-After"])
          raise RateLimitError.new(
            "Rate limit exceeded for provider #{@provider} (HTTP 429): #{message}",
            provider: @provider,
            status: status,
            retry_after: retry_after,
            response_body: truncate_body(body)
          )
        else
          raise ProviderError.new(
            "Provider #{@provider} returned HTTP #{status}: #{message}",
            provider: @provider,
            status: status,
            response_body: truncate_body(body)
          )
        end
      end

      def parse_json(body)
        return {} if body.nil? || body.strip.empty?

        JSON.parse(body)
      rescue JSON::ParserError => e
        raise InvalidResponseError.new(
          "Provider #{@provider} returned invalid JSON: #{e.message}",
          provider: @provider,
          response_body: truncate_body(body.to_s)
        )
      end

      def extract_error_message(body, status)
        parsed = JSON.parse(body)
        msg = case parsed
              when Hash
                if parsed["error"].is_a?(Hash)
                  parsed.dig("error", "message") || parsed["error"].to_s
                else
                  parsed["error"] || parsed["message"] || parsed["detail"]
                end
              end
        sanitize_error_text((msg || "HTTP #{status}").to_s)
      rescue JSON::ParserError
        sanitize_error_text(truncate_body(body))
      end

      def sanitize_error_text(text)
        text
          .gsub(/Bearer\s+[A-Za-z0-9._\-]+/i, "Bearer [FILTERED]")
          .gsub(/(?:sk|pk|AIza|xoxb|ghp)[-_A-Za-z0-9]{10,}/, "[FILTERED]")
      end

      def truncate_body(body, limit: 500)
        str = sanitize_error_text(body.to_s)
        str.length > limit ? "#{str[0, limit]}..." : str
      end

      def parse_retry_after(header)
        return nil if header.nil? || header.strip.empty?

        Float(header)
      rescue ArgumentError
        nil
      end
    end
  end
end
