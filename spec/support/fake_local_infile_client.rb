# typed: false
# frozen_string_literal: true

# Stands in for a MySQL server's local_infile setting, so no spec needs SET GLOBAL on a real server.
# CI's database user has no SYSTEM_VARIABLES_ADMIN privilege, and a real server's setting is shared across processes.
class FakeLocalInfileClient
  attr_reader :statements, :value

  def initialize(enabled:, deny: [])
    @value = enabled ? 1 : 0
    @deny = deny
    @statements = []
  end

  def sets
    @statements.grep(/\ASET GLOBAL/)
  end

  def query(sql, **)
    @statements << sql
    raise Mysql2::Error, "Access denied; you need (at least one of) the SUPER or SYSTEM_VARIABLES_ADMIN privilege(s)" if @deny.any? { |d| sql.include?(d) }

    if sql.start_with?("SET GLOBAL")
      @value = sql[/= (\d)/, 1].to_i
      []
    else
      [[@value]]
    end
  end
end
