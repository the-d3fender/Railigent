# frozen_string_literal: true

require "erb"

module Railigent
  module Streaming
    # Broadcasts streamed text deltas to Turbo Streams with HTML escaping by default
    # to mitigate XSS from untrusted model output.
    class TurboBroadcaster
      def initialize(streamable:, target:, channel: nil, escape_html: true)
        @streamable = streamable
        @target = target
        @channel = channel
        @escape_html = escape_html
      end

      def call(chunk)
        return unless chunk.text? && chunk.delta && !chunk.delta.empty?

        turbo_channel = @channel || (defined?(::Turbo::StreamsChannel) ? ::Turbo::StreamsChannel : nil)
        unless turbo_channel
          raise ConfigurationError, "Turbo::StreamsChannel is not available. Install turbo-rails or pass channel:."
        end

        content = @escape_html ? ERB::Util.html_escape(chunk.delta) : chunk.delta
        turbo_channel.broadcast_append_to(@streamable, target: @target, html: content)
      end

      def to_proc
        method(:call).to_proc
      end
    end
  end
end
