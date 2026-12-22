# frozen_string_literal: true

module RedmineMcp
  # Shortens what Rails writes to the request log for an MCP request.
  #
  # Rails logs a request's parameters before the controller runs, and a JSON-RPC
  # body is all parameters, so without this the log would hold issue and wiki
  # text, download URLs and whole files sent as base64. Every text value of an
  # MCP request is cut to its first LIMIT characters, followed by its full
  # length. The method, the tool or prompt name and a resource URI stay whole:
  # they say what was called. Numbers and booleans are not text and stay too.
  module RequestLog
    LIMIT = 20
    CONTROLLER = 'mcp'

    # Registered in Rails' filter_parameters by init.rb, so Rails calls it for
    # each value of every request to Redmine. It gets no path to the value, only
    # its key and the request's unfiltered parameters. Rails hands over a copy
    # of the value and logs what is left of it.
    FILTER = lambda do |key, value, request_params|
      RequestLog.shorten!(key, value, request_params)
    end

    module_function

    def shorten!(key, value, request_params)
      return unless value.is_a?(String) && value.length > LIMIT
      return unless request_params.is_a?(Hash) && request_params['controller'] == CONTROLLER
      return if names_the_call?(key, value, request_params)

      value.replace("#{value[0, LIMIT]}... (#{value.length} chars)")
    end

    # An argument that shares both its key and its value with one of these is
    # left whole as well, which shows nothing the line does not already hold.
    def names_the_call?(key, value, request_params)
      case key
      when 'method'
        value == request_params['method']
      when 'name', 'uri'
        call = request_params['params']
        call.is_a?(Hash) && value == call[key]
      else
        false
      end
    end
  end
end
