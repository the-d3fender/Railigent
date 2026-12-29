# Streaming with Rails

Railigent provides a provider-neutral `Railigent::Execution::StreamChunk` interface across Ollama, OpenAI, Anthropic, Gemini, and Mock providers.

## 1. Rails Controller (Server-Sent Events with `ActionController::Live`)

```ruby
class ChatsController < ApplicationController
  include ActionController::Live

  def stream
    response.headers["Content-Type"] = "text/event-stream"
    response.headers["Cache-Control"] = "no-cache"
    response.headers["X-Accel-Buffering"] = "no"

    sse = Railigent::Streaming::SSEFormatter.new(response.stream)
    cancellation = Railigent::Execution::CancellationToken.new

    SupportAgent.stream(
      params.require(:prompt),
      actor: current_user,
      cancellation: cancellation,
      &sse
    )
  rescue ActionController::Live::ClientDisconnected
    cancellation&.cancel!(reason: "Client disconnected")
  rescue Railigent::Error => e
    sse&.write_error(e)
  ensure
    response.stream.close
  end
end
```

## 2. Action Cable Channel

```ruby
class AgentChannel < ApplicationCable::Channel
  def subscribed
    stream_from "agent_chat_#{current_user.id}"
  end

  def ask(data)
    broadcaster = Railigent::Streaming::CableBroadcaster.new(
      stream_name: "agent_chat_#{current_user.id}"
    )

    SupportAgent.stream(data["prompt"].to_s, actor: current_user, &broadcaster)
  end
end
```

## 3. Turbo Streams (with Default HTML Escaping)

`Railigent::Streaming::TurboBroadcaster` appends streamed deltas to a DOM target and HTML-escapes model output by default to protect against XSS:

```ruby
# app/jobs/stream_reply_job.rb
class StreamReplyJob < ApplicationJob
  def perform(conversation_id, prompt)
    broadcaster = Railigent::Streaming::TurboBroadcaster.new(
      streamable: "conversation_#{conversation_id}",
      target: "assistant_reply_#{conversation_id}"
    )

    SupportAgent.stream(prompt, conversation: conversation_id, &broadcaster)
  end
end
```

In your ERB view:

```erb
<%= turbo_stream_from "conversation_#{@conversation_id}" %>
<div id="assistant_reply_<%= @conversation_id %>"></div>
```
