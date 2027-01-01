# typed: strict
# frozen_string_literal: true

require "socket"

module Morph
  module MysqlMigration
    # Stops the migration from writing to the live server if the target URL is wrong.
    #
    # The address alone is not enough: the live server is reached through an SSH tunnel, so it looks like 127.0.0.1.
    # MySQL reports its own machine's name even through a tunnel, so only the new server's name is accepted.
    module TargetGuard
      extend T::Sig

      # The old morph.io server. An address, not a name, because morph.io moves to the new server at cutover.
      LIVE_ADDRESS = "173.255.208.251"
      NEW_SERVER_NAME = "morph2026"

      sig { params(host: String).void }
      def self.check_address!(host)
        return unless addresses(host).include?(LIVE_ADDRESS)

        raise TargetRefused, "refusing to use #{host} as the target: it is the live morph.io server"
      end

      # Call this before anything is written
      sig { params(client: T.untyped).void }
      def self.check_server_name!(client)
        name = client.query("SELECT @@hostname", as: :array).first.first.to_s
        return if name == NEW_SERVER_NAME

        raise TargetRefused, "refusing to write to MySQL on #{name.inspect}: only #{NEW_SERVER_NAME} is allowed, and this could be the live server"
      end

      # A name that does not resolve cannot be connected to either, so it is left for the connection to report
      sig { params(host: String).returns(T::Array[String]) }
      def self.addresses(host)
        Addrinfo.getaddrinfo(host, nil, :INET, :STREAM).map(&:ip_address)
      rescue SocketError
        []
      end
      private_class_method :addresses
    end
  end
end
