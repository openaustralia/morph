# typed: strict
# frozen_string_literal: true

module Morph
  module MysqlMigration
    # Raised when the database user cannot set local_infile, before anything has been loaded
    class LocalInfilePrivilegeMissing < StandardError; end
  end
end
