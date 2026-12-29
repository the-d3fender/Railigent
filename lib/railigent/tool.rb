# frozen_string_literal: true

module Railigent
  module Tool
    class << self
      def register(name, tool_class_or_callable = nil, **options, &block)
        Registry.register(name, tool_class_or_callable, **options, &block)
      end

      def unregister(name)
        Registry.unregister(name)
      end

      def registered?(name)
        Registry.registered?(name)
      end

      def reset_registry!
        Registry.reset!
      end
    end
  end
end
