# frozen_string_literal: true

module Railigent
  module Memory
    # Active Record models for optional database persistence.
    # Loaded lazily only when ActiveRecord::Base is available.
    module Records
      class ApplicationRecord < ::ActiveRecord::Base
        self.abstract_class = true
      end

      class Conversation < ApplicationRecord
        self.table_name = "railigent_conversations"

        has_many :messages,
                 class_name: "Railigent::Memory::Records::Message",
                 foreign_key: :conversation_id,
                 dependent: :destroy
        has_many :agent_runs,
                 class_name: "Railigent::Memory::Records::AgentRun",
                 foreign_key: :conversation_id,
                 dependent: :destroy
      end

      class Message < ApplicationRecord
        self.table_name = "railigent_messages"

        belongs_to :conversation,
                   class_name: "Railigent::Memory::Records::Conversation",
                   foreign_key: :conversation_id

        validates :role, presence: true
      end

      class AgentRun < ApplicationRecord
        self.table_name = "railigent_agent_runs"

        belongs_to :conversation,
                   class_name: "Railigent::Memory::Records::Conversation",
                   foreign_key: :conversation_id
        has_many :tool_executions,
                 class_name: "Railigent::Memory::Records::ToolExecution",
                 foreign_key: :agent_run_id,
                 dependent: :destroy

        validates :agent_name, presence: true
        validates :status, presence: true
      end

      class ToolExecution < ApplicationRecord
        self.table_name = "railigent_tool_executions"

        belongs_to :agent_run,
                   class_name: "Railigent::Memory::Records::AgentRun",
                   foreign_key: :agent_run_id

        validates :tool_name, presence: true
        validates :status, presence: true
      end
    end
  end
end
