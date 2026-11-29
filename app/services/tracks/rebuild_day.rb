# frozen_string_literal: true

# Rebuilds tracks for one calendar day in the user's timezone.
# ParallelGenerator deletes tracks that overlap that day, then enqueues
# replacements from the points in the same window. Visits are not removed.
class Tracks::RebuildDay
  def self.enqueue(user, date)
    return if user.blank? || date.blank?

    Time.use_zone(user.timezone_iana) do
      day = date.to_date.in_time_zone
      Tracks::ParallelGeneratorJob.perform_later(
        user.id,
        start_at: day.beginning_of_day,
        end_at: day.end_of_day,
        mode: :bulk
      )
    end
  end
end
