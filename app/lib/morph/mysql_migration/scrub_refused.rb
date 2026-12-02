# typed: strict
# frozen_string_literal: true

module Morph
  module MysqlMigration
    # Raised when the scrub is asked to run somewhere it must not
    class ScrubRefused < StandardError; end
  end
end
