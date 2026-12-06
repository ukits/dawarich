# frozen_string_literal: true

module Visits
  # Fixes visits.duration from started_at/ended_at without touching the clock.
  # Used by the dry-run rake and by track rebuild (ParallelGenerator) so stale
  # minute totals catch up when tracks are regenerated around visits.
  class DurationRecalculator
    SQL_MISMATCH = <<~SQL.squish.freeze
      duration IS DISTINCT FROM
      ((EXTRACT(EPOCH FROM (ended_at - started_at)) / 60)::integer)
    SQL

    def self.call(user: nil, start_at: nil, end_at: nil, dry_run: false, sample_limit: 20)
      new(user:, start_at:, end_at:, dry_run:, sample_limit:).call
    end

    def initialize(user: nil, start_at: nil, end_at: nil, dry_run: false, sample_limit: 20)
      @user = user
      @start_at = start_at
      @end_at = end_at
      @dry_run = dry_run
      @sample_limit = sample_limit
    end

    def call
      relation = mismatched_scope
      total = relation.count
      samples = relation.limit(sample_limit).pluck(:id, :started_at, :ended_at, :duration)

      updated = 0
      unless dry_run || total.zero?
        # update_all skips AR callbacks — clocks stay put, no track rebuild loop.
        updated = relation.update_all(<<~SQL.squish)
          duration = ((EXTRACT(EPOCH FROM (ended_at - started_at)) / 60)::integer),
          updated_at = NOW()
        SQL
      end

      { total:, updated:, samples:, dry_run: }
    end

    private

    attr_reader :user, :start_at, :end_at, :dry_run, :sample_limit

    def mismatched_scope
      scope = Visit.unscoped.where.not(started_at: nil, ended_at: nil).where(SQL_MISMATCH)
      scope = scope.where(user_id: user.id) if user
      if start_at || end_at
        from = start_at || Time.zone.at(0)
        to = end_at || Time.zone.at(10.years.from_now)
        scope = scope.where('started_at <= ? AND ended_at >= ?', to, from)
      end
      scope
    end
  end
end
