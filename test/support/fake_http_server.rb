# frozen_string_literal: true

require "socket"
require "json"

# Lightweight stdlib TCP HTTP server for testing real Net::HTTP requests,
# headers, retries, timeouts, NDJSON, and SSE streaming without external gems.
class FakeHTTPServer
  attr_reader :port, :requests

  def initialize(&handler)
    @handler = handler
    @requests = []
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.addr[1]
    @running = true
    @thread = Thread.new { serve_loop }
  end

  def base_url
    "http://127.0.0.1:#{@port}"
  end

  def shutdown
    @running = false
    @server.close unless @server.closed?
    @thread.join(1)
  rescue StandardError
    nil
  end

  private

  def serve_loop
    while @running
      client = begin
        @server.accept
      rescue IOError, Errno::EBADF
        break
      end

      handle_client(client)
    end
  end

  def handle_client(client)
    request_line = client.gets
    return unless request_line

    method, path, = request_line.strip.split(" ", 3)
    headers = {}
    while (line = client.gets) && line != "\r\n" && line != "\n"
      key, val = line.split(":", 2)
      headers[key.downcase.strip] = val.to_s.strip if key
    end

    content_length = headers["content-length"].to_i
    body = content_length.positive? ? client.read(content_length) : ""
    parsed_body = begin
      body.empty? ? nil : JSON.parse(body)
    rescue JSON::ParserError
      body
    end

    req = {
      method: method,
      path: path,
      headers: headers,
      raw_body: body,
      body: parsed_body
    }
    @requests << req

    status, resp_headers, resp_body = @handler.call(req, @requests.length)
    status ||= 200
    resp_headers ||= { "Content-Type" => "application/json" }
    resp_body ||= "{}"

    client.write("HTTP/1.1 #{status} OK\r\n")
    resp_headers.each { |k, v| client.write("#{k}: #{v}\r\n") }
    client.write("Content-Length: #{resp_body.bytesize}\r\n")
    client.write("Connection: close\r\n\r\n")
    client.write(resp_body)
  rescue StandardError
    nil
  ensure
    client.close if client && !client.closed?
  end
end
