# frozen_string_literal: true

require "erb"

module Railigent
  module Streaming
    # Helper for broadcasting provider-neutral streaming chunks over
    # Action Cable or Turbo Streams without coupling core agents to web transport.
    class Broadcaster
      # Builds a streaming callback that broadcasts each chunk to an Action Cable stream.
      def self.action_cable(stream_name, server: nil)
        cable_server = server || (defined?(ActionCable) ? ActionCable.server : nil)
        unless cable_server
          raise ConfigurationError, "ActionCable is not loaded. Pass server: explicitly or load action_cable."
        end

        lambda do |chunk|
          cable_server.broadcast(stream_name, chunk.to_h)
        end
      end

      # Builds a streaming callback that appends text deltas via Turbo Streams.
      def self.turbo_stream(stream_name, target:, channel: nil, &html_builder)
        turbo_channel = channel || (defined?(Turbo::StreamsChannel) ? Turbo::StreamsChannel : nil)
        unless turbo_channel
          raise ConfigurationError, "Turbo::StreamsChannel is not loaded. Pass channel: explicitly or install turbo-rails."
        end

        lambda do |chunk|
          next unless chunk.text? && chunk.delta && !chunk.delta.empty?

          html = html_builder ? html_builder.call(chunk) : ERB::Util.html_escape(chunk.delta)
          turbo_channel.broadcast_append_to(stream_name, target: target, html: html)
        end
      end
    end
  end
end
