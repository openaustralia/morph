# typed: strict
# frozen_string_literal: true

module Morph
  module MysqlMigration
    # Raised when the target is, or could be, the live server
    class TargetRefused < StandardError; end
  end
end
