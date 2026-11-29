# frozen_string_literal: true

namespace :points do
  desc 'Count points on DATE (YYYY-MM-DD) with neither visit nor track. USER_ID or USER_EMAIL. Always 0 after recalc.'
  task dwell_coverage: :environment do
    user = if ENV['USER_ID'].present?
             User.find(ENV['USER_ID'])
           else
             User.find_by!(email: ENV.fetch('USER_EMAIL'))
           end
    date = ENV.fetch('DATE')
    puts Locations::DwellBoundary::Coverage.report(user: user, date: date)
    puts Locations::DwellBoundary::BoundaryDiff.report(user: user, date: date) if ENV['BOUNDARY_DIFF'].present?
    puts <<~USAGE

      Recalculate that local day, then run this task again.
      Suggested visits (does not move confirmed visits):
        user = User.find(#{user.id})
        day = Time.find_zone(user.timezone).parse('#{date}')
        Visits::Detection::Runner.new(user, start_at: day.beginning_of_day, end_at: day.end_of_day).call
      Tracks for the same range:
        Tracks::ParallelGeneratorJob.perform_later(#{user.id}, start_at: day.beginning_of_day, end_at: day.end_of_day, mode: :bulk)
      Manual boundary versus the detector, without writing:
        BOUNDARY_DIFF=1
      No migration. Existing rows change only when those jobs run.
    USAGE
  end
end
