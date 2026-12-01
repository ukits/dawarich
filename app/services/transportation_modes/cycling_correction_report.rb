# frozen_string_literal: true

module TransportationModes
  # Reclassifies tracks in a date range and reports the cycling-correction
  # diff: per day, segment count and distance by mode before and after the
  # post-process, plus each inferred cycling segment that changed.
  class CyclingCorrectionReport
    def self.call(from:, to:, user: nil)
      new(from, to, user).call
    end

    # Pure tally used by the rake output and by the reproduction spec.
    # track_results: timezone, before, after, preserved, changes.
    def self.aggregate(track_results, from:, to:)
      buckets = {}
      Array(track_results).each do |result|
        zone = result[:timezone]
        add_segments(buckets, result[:before], zone, from, to, :before)
        add_segments(buckets, result[:after], zone, from, to, :after)
        add_segments(buckets, preserved_hashes(result[:preserved]), zone, from, to, :before)
        add_segments(buckets, preserved_hashes(result[:preserved]), zone, from, to, :after)
        Array(result[:changes]).each do |change|
          date = change.start_at.in_time_zone(zone).to_date
          next unless date.between?(from, to)

          day = bucket(buckets, date)
          day[:zone] ||= zone
          day[:changes] << change
        end
      end
      buckets.keys.sort.map { |date| buckets[date].merge(date: date) }
    end

    def self.format(days)
      return 'no tracks' if days.empty?

      days.map { |day| format_day(day) }.join("\n\n")
    end

    def self.add_segments(buckets, segments, zone, from, to, side)
      Array(segments).each do |segment|
        start_at = segment[:start_at]
        next if start_at.nil?

        date = start_at.in_time_zone(zone).to_date
        next unless date.between?(from, to)

        mode = segment[:mode].to_s
        tally = bucket(buckets, date)[side][mode]
        tally[:count] += 1
        tally[:distance] += segment[:distance].to_i
      end
    end

    def self.bucket(buckets, date)
      buckets[date] ||= {
        before: Hash.new { |modes, mode| modes[mode] = { count: 0, distance: 0 } },
        after: Hash.new { |modes, mode| modes[mode] = { count: 0, distance: 0 } },
        changes: [],
        zone: nil
      }
    end

    def self.preserved_hashes(preserved)
      Array(preserved).filter_map do |segment|
        next if segment.start_at.nil?

        {
          mode: segment.transportation_mode,
          start_at: segment.start_at,
          end_at: segment.end_at,
          distance: segment.distance
        }
      end
    end

    def self.format_day(day)
      changes = day[:changes].map { |change| format_change(change, day[:zone]) }
      modes = (day[:before].keys + day[:after].keys).uniq.sort
      lines = [
        day[:date].iso8601,
        "  before  #{format_modes(day[:before], modes)}",
        "  after   #{format_modes(day[:after], modes)}"
      ]
      lines << '  changed' if changes.any?
      lines.concat(changes)
      lines.join("\n")
    end

    def self.format_modes(tally, modes)
      return 'none' if modes.empty?

      modes.map do |mode|
        stat = tally[mode] || { count: 0, distance: 0 }
        "#{mode} #{stat[:count]} / #{stat[:distance]} m"
      end.join(', ')
    end

    def self.format_change(change, zone)
      zone ||= Time.zone
      start_at = change.start_at.in_time_zone(zone)
      end_at = change.end_at.in_time_zone(zone)
      speed = change.max_speed_kmh.nil? ? 'n/a' : format('%.2f km/h', change.max_speed_kmh)
      start_label = start_at.strftime('%Y-%m-%d %H:%M:%S')
      end_label = end_at.strftime('%H:%M:%S')
      "    #{start_label}–#{end_label}  condition #{change.condition}  max #{speed}"
    end

    def initialize(from, to, user)
      @from = from
      @to = to
      @user = user
    end

    def call
      days = self.class.aggregate(reclassify_tracks, from: @from, to: @to)
      self.class.format(days)
    end

    private

    def reclassify_tracks
      users.flat_map do |user|
        zone = ActiveSupport::TimeZone[user.timezone] || Time.zone
        tracks_for(user, zone).map { |track| reclassify_track(track, zone) }
      end
    end

    def users
      return User.where(id: @user.id) if @user

      User.where(id: Track.select(:user_id))
    end

    def tracks_for(user, zone)
      start_time = zone.parse(@from.to_s).beginning_of_day
      end_time = zone.parse(@to.to_s).end_of_day
      user.tracks.where('start_at <= ? AND end_at >= ?', end_time, start_time).includes(:user)
    end

    def reclassify_track(track, zone)
      explanation = nil
      preserved = []
      Track.transaction do
        preserved = track.track_segments.manually_corrected.to_a
        track.track_segments.auto_classified.delete_all
        detector = Detector.new(
          track,
          enabled_modes: Users::SafeSettings.new(track.user.settings || {}).enabled_transportation_modes,
          preserved: preserved,
          fallback: false
        )
        segments = detector.call
        TrackSegments::BulkInserter.call(track, segments) if segments.any?
        recompute_dominant_mode(track)
        explanation = detector.correction_explanation
      end
      {
        timezone: zone,
        before: explanation[:before],
        after: explanation[:after],
        preserved: preserved,
        changes: explanation[:changes]
      }
    rescue StandardError => e
      ExceptionReporter.call(e, "Cycling correction report failed for track #{track.id}")
      { timezone: zone, before: [], after: [], preserved: [], changes: [] }
    end

    def recompute_dominant_mode(track)
      segments = track.track_segments.reload.to_a
      mode = segments.any? ? Track.pick_dominant_mode(segments) : :unknown
      track.update_column(:dominant_mode, mode || :unknown)
      Tracks::TileEpoch.bump_range(track.user_id, track.start_at.to_i, track.end_at.to_i)
    end
  end
end
