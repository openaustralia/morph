# typed: strict
# frozen_string_literal: true

module Morph
  module MysqlMigration
    # Switches the server's global local_infile on for the length of a block and off again afterwards.
    #
    # MySQL Shell's loadDump needs local_infile ON on the target, and does not set it itself: it stops with
    # "local_infile disabled in server" if it is OFF (checked in the 8.4.8 source, load_dump_options.cc). Production's
    # configuration file keeps it OFF at all times, so the backfill turns it on at runtime for each nightly slot.
    # A server restart puts it back to the file's OFF, which is the safe way for this to fail.
    #
    # SET GLOBAL needs the SYSTEM_VARIABLES_ADMIN privilege, or the deprecated SUPER
    # (MySQL 8.4 reference, "System variable privileges"). Without it the block never starts.
    class LocalInfile
      extend T::Sig

      PRIVILEGE_MESSAGE = "the database user cannot set local_infile: SET GLOBAL needs the SYSTEM_VARIABLES_ADMIN privilege " \
                          "(or the deprecated SUPER). Grant it for the backfill, or turn local_infile on and off by hand"

      sig { params(client: T.untyped).void }
      def initialize(client)
        @client = client
      end

      sig { returns(T::Boolean) }
      def enabled?
        @client.query("SELECT @@GLOBAL.local_infile", as: :array).first.first.to_i == 1
      end

      # Turns it on, runs the block, and turns it off again whether the block finishes, raises or is interrupted.
      # It is always left off, not put back as it was, because the configuration file's value is OFF.
      sig { type_parameters(:U).params(block: T.proc.returns(T.type_parameter(:U))).returns(T.type_parameter(:U)) }
      def while_enabled(&block)
        check_privilege!
        set(1)
        failed = T.let(true, T::Boolean)
        begin
          result = yield
          failed = false
          result
        ensure
          turn_off(failed)
        end
      end

      private

      # Sets the variable to the value it already has, which changes nothing but needs exactly the privilege that
      # turning it on needs, so a missing privilege is found before anything is loaded.
      sig { void }
      def check_privilege!
        set(enabled? ? 1 : 0)
      rescue Mysql2::Error => e
        raise LocalInfilePrivilegeMissing, "#{PRIVILEGE_MESSAGE} (#{e.message})"
      end

      sig { params(value: Integer).void }
      def set(value)
        @client.query("SET GLOBAL local_infile = #{value}")
      end

      # If it cannot be turned off, say so loudly. When the block has already failed that error is the one that
      # matters, so this does not replace it.
      sig { params(block_failed: T::Boolean).void }
      def turn_off(block_failed)
        set(0)
      rescue Mysql2::Error => e
        message = "local_infile may still be ON: run SET GLOBAL local_infile = 0 (#{e.message})"
        raise message unless block_failed

        warn message
      end
    end
  end
end
