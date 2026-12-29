# frozen_string_literal: true

module Railigent
  # Persistence layer supporting stateless execution (:none),
  # in-memory storage (:in_memory), optional Active Record (:active_record),
  # or custom Store adapters.
  module Memory
    class << self
      def resolve(setting)
        case setting
        when nil, false, :none
          nil
        when :in_memory
          in_memory_store
        when :active_record
          ActiveRecordStore.new
        when Store
          setting
        else
          if setting.respond_to?(:create_run) && setting.respond_to?(:find_conversation)
            setting
          else
            raise ConfigurationError, "Unknown persistence store: #{setting.inspect}. Expected :none, :in_memory, :active_record, or a Railigent::Memory::Store instance."
          end
        end
      end

      def in_memory_store
        @in_memory_store ||= InMemoryStore.new
      end

      def reset_in_memory_store!
        @in_memory_store = InMemoryStore.new
      end
    end
  end
end
