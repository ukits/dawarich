# frozen_string_literal: true

namespace :visits do
  desc 'Recalculate visits.duration from started_at/ended_at. DRY_RUN=1 (default) lists; DRY_RUN=0 writes.'
  task recalculate_duration: :environment do
    dry_run = ENV.fetch('DRY_RUN', '1') != '0'
    sample_limit = ENV.fetch('SAMPLE_LIMIT', '20').to_i
    user = User.find_by(id: ENV['USER_ID']) if ENV['USER_ID'].present?

    result = Visits::DurationRecalculator.call(
      user: user,
      dry_run: dry_run,
      sample_limit: sample_limit
    )

    puts "Mismatched visits: #{result[:total]}"
    puts dry_run ? 'DRY_RUN=1 — no rows will be updated' : 'DRY_RUN=0 — applying updates via update_all'

    result[:samples].each do |id, started_at, ended_at, duration|
      expected = Visit.expected_duration_minutes(started_at, ended_at)
      puts "  id=#{id} duration=#{duration} expected=#{expected} " \
           "started_at=#{started_at.iso8601} ended_at=#{ended_at.iso8601}"
    end
    extra = result[:total] - result[:samples].size
    puts "  … (#{extra} more)" if extra.positive?

    puts "Done. Updated #{result[:updated]} visit(s)." unless dry_run
  end
end
