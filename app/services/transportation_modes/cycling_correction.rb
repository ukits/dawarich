# frozen_string_literal: true

module TransportationModes
  # Post-process SegmentAssembler output. Only inferred cycling is eligible.
  # A user-chosen mode (any other source, including hints+inferred and
  # manually corrected segments passed in as preserved) is left as it is.
  #
  # Cycling stays only when all three hold:
  #   1. it does not touch a driving segment on this track
  #   2. its own max speed is below the segment limit
  #   3. max speed within the distance window before and after is below the context limit
  # Otherwise it becomes driving and merges with a neighboring auto driving segment.
  #
  # Speed is haversine (Earth radius 6371 km) over the time between consecutive
  # points. A fix with accuracy >= 30 m, missing, or <= 0 is left out of the max.
  # The window stops at a visit or at a stop of break_stop_s or longer
  # (a gap that long, or continuous movement under 1 km/h).
  class CyclingCorrection
    EARTH_RADIUS_KM = 6371.0
    ACCURACY_LIMIT_M = 30.0
    STOP_SPEED_KMH = 1.0
    ADJACENT_S = 1

    Settings = Struct.new(
      :enabled, :max_segment_speed_kmh, :context_max_speed_kmh,
      :context_distance_m, :break_stop_s, keyword_init: true
    )
    Change = Struct.new(:start_at, :end_at, :condition, :max_speed_kmh, keyword_init: true)
    Result = Struct.new(:segments, :changes, keyword_init: true)

    def self.settings_for(user:, enabled_modes:)
      safe = Users::SafeSettings.new(user&.settings || {})
      modes = Array(enabled_modes).map(&:to_s)
      Settings.new(
        enabled: safe.cycling_correction_enabled? && modes.include?('cycling'),
        max_segment_speed_kmh: safe.cycling_max_segment_speed_kmh,
        context_max_speed_kmh: safe.cycling_context_max_speed_kmh,
        context_distance_m: safe.cycling_context_distance_m,
        break_stop_s: safe.cycling_context_break_stop_s
      )
    end

    def self.call(segments:, rows:, preserved: [], visits: [], settings:)
      new(segments, rows, preserved, visits, settings).call
    end

    def initialize(segments, rows, preserved, visits, settings)
      @segments = segments
      @rows = rows.sort_by { |row| [row[:ts].to_i, row[:point_id].to_i] }
      @preserved = preserved
      @visits = normalize_visits(visits)
      @settings = settings
    end

    def call
      return Result.new(segments: @segments, changes: []) unless @settings.enabled

      timeline = build_timeline
      changes = []
      converted = @segments.map do |segment|
        next segment unless inferred_cycling?(segment)

        condition = failing_condition(segment, timeline)
        next segment unless condition

        changes << Change.new(
          start_at: segment[:start_at], end_at: segment[:end_at],
          condition: condition, max_speed_kmh: round_speed(segment_max_speed(segment))
        )
        segment.merge(mode: :driving)
      end
      Result.new(segments: merge_driving(converted), changes: changes)
    end

    private

    def inferred_cycling?(segment)
      segment[:mode].to_sym == :cycling && segment[:source].to_s == 'inferred'
    end

    def failing_condition(segment, timeline)
      return 1 if touches_driving?(segment, timeline)

      max_speed = segment_max_speed(segment)
      return 2 if max_speed && max_speed >= @settings.max_segment_speed_kmh

      context = context_max_speed(segment)
      return 3 if context && context >= @settings.context_max_speed_kmh

      nil
    end

    def build_timeline
      autos = @segments.map do |segment|
        { segment: segment, mode: segment[:mode], start_at: segment[:start_at], end_at: segment[:end_at] }
      end
      manuals = @preserved.filter_map do |segment|
        next if segment.start_at.nil? || segment.end_at.nil?

        { segment: segment, mode: segment.transportation_mode, start_at: segment.start_at, end_at: segment.end_at }
      end
      autos + manuals
    end

    def touches_driving?(segment, timeline)
      timeline.any? do |other|
        next false if other[:segment].equal?(segment)
        next false unless other[:mode].to_sym == :driving

        adjacent_times?(segment, other)
      end
    end

    def adjacent_times?(left, right)
      left_start = left[:start_at].to_i
      left_end = left[:end_at].to_i
      right_start = right[:start_at].to_i
      right_end = right[:end_at].to_i
      if left_end <= right_start
        (right_start - left_end) <= ADJACENT_S
      elsif right_end <= left_start
        (left_start - right_end) <= ADJACENT_S
      else
        true
      end
    end

    def segment_max_speed(segment)
      max_speed_between(indexes_for(segment))
    end

    def max_speed_between(indexes)
      present = indexes.to_set
      max = nil
      indexes.each do |index|
        next unless present.include?(index + 1)

        speed = leg_speed_kmh(@rows[index], @rows[index + 1])
        next if speed.nil?

        max = speed if max.nil? || speed > max
      end
      max
    end

    def context_max_speed(segment)
      indexes = indexes_for(segment)
      return nil if indexes.empty?

      [directional_max(indexes.first, -1), directional_max(indexes.last, 1)].compact.max
    end

    def directional_max(origin, step)
      max_speed = nil
      accumulated = 0.0
      stationary_for = 0.0
      index = origin
      while (index + step).between?(0, @rows.size - 1)
        nxt = index + step
        earlier, later = step.positive? ? [@rows[index], @rows[nxt]] : [@rows[nxt], @rows[index]]
        dt = later[:ts].to_i - earlier[:ts].to_i
        break if dt >= @settings.break_stop_s
        break if hits_visit?(earlier, later)

        distance = haversine_m(earlier, later)
        break if accumulated + distance > @settings.context_distance_m

        speed = leg_speed_kmh(earlier, later)
        if speed && speed < STOP_SPEED_KMH
          stationary_for += dt
          break if stationary_for >= @settings.break_stop_s
        elsif speed
          stationary_for = 0.0
          max_speed = speed if max_speed.nil? || speed > max_speed
        else
          stationary_for = 0.0
        end

        accumulated += distance
        index = nxt
      end
      max_speed
    end

    # The step lands on a visit, or a visit sits in the gap between the two fixes.
    def hits_visit?(earlier, later)
      return true if later[:visit_id].present?
      return true if point_time_in_visit?(later)

      earlier_ts = earlier[:ts].to_i
      later_ts = later[:ts].to_i
      @visits.any? { |visit| earlier_ts < visit[:end_ts] && later_ts > visit[:start_ts] }
    end

    def point_time_in_visit?(row)
      ts = row[:ts].to_i
      @visits.any? { |visit| ts >= visit[:start_ts] && ts <= visit[:end_ts] }
    end

    def indexes_for(segment)
      start_ts = segment[:start_at].to_i
      end_ts = segment[:end_at].to_i
      @rows.each_index.select do |index|
        ts = @rows[index][:ts].to_i
        ts >= start_ts && ts <= end_ts
      end
    end

    def leg_speed_kmh(earlier, later)
      return nil unless usable_accuracy?(earlier) && usable_accuracy?(later)

      dt = later[:ts].to_i - earlier[:ts].to_i
      return nil unless dt.positive?

      (haversine_m(earlier, later) / dt) * 3.6
    end

    def usable_accuracy?(row)
      accuracy = row[:accuracy]
      return false if accuracy.nil?

      accuracy = accuracy.to_f
      accuracy.positive? && accuracy < ACCURACY_LIMIT_M
    end

    def haversine_m(left, right)
      lat1 = left[:lat]
      lon1 = left[:lon]
      lat2 = right[:lat]
      lon2 = right[:lon]
      return 0.0 if [lat1, lon1, lat2, lon2].any?(&:nil?)

      radians = Math::PI / 180.0
      lat_delta = (lat2 - lat1) * radians
      lon_delta = (lon2 - lon1) * radians
      haversine = (Math.sin(lat_delta / 2)**2) +
                  (Math.cos(lat1 * radians) * Math.cos(lat2 * radians) * (Math.sin(lon_delta / 2)**2))
      2 * EARTH_RADIUS_KM * 1000.0 * Math.asin(Math.sqrt(haversine))
    end

    def merge_driving(segments)
      merged = []
      segments.sort_by { |segment| segment[:start_at] }.each do |segment|
        previous = merged.last
        if previous && driving?(previous) && driving?(segment) && adjacent_times?(previous, segment)
          merged[-1] = combine(previous, segment)
        else
          merged << segment
        end
      end
      merged
    end

    def driving?(segment)
      segment[:mode].to_sym == :driving
    end

    def combine(left, right)
      start_at = [left[:start_at], right[:start_at]].min
      end_at = [left[:end_at], right[:end_at]].max
      distance = left[:distance].to_i + right[:distance].to_i
      duration = end_at.to_i - start_at.to_i
      left.merge(
        mode: :driving,
        start_at: start_at, end_at: end_at,
        path_wkt: linestring_wkt(rows_between(start_at, end_at)),
        distance: distance, duration: duration,
        avg_speed: duration.positive? ? ((distance / duration.to_f) * 3.6).round(2) : 0.0,
        max_speed: [left[:max_speed], right[:max_speed]].compact.max,
        confidence: lower_confidence(left, right),
        confidence_score: weighted_score(left, right),
        source: merged_source(left, right)
      )
    end

    def rows_between(start_at, end_at)
      start_ts = start_at.to_i
      end_ts = end_at.to_i
      @rows.select { |row| row[:ts].to_i >= start_ts && row[:ts].to_i <= end_ts }
    end

    def linestring_wkt(segment_rows)
      coords = segment_rows.filter_map do |row|
        "#{row[:lon]} #{row[:lat]}" if row[:lon] && row[:lat]
      end
      return nil if coords.size < 2

      "LINESTRING(#{coords.join(', ')})"
    end

    def lower_confidence(left, right)
      rank = { low: 0, medium: 1, high: 2 }
      left_rank = rank[left[:confidence].to_sym] || 0
      right_rank = rank[right[:confidence].to_sym] || 0
      left_rank <= right_rank ? left[:confidence] : right[:confidence]
    end

    def weighted_score(left, right)
      left_weight = left[:duration].to_i
      right_weight = right[:duration].to_i
      total = left_weight + right_weight
      return left[:confidence_score] if total.zero?

      (((left[:confidence_score].to_f * left_weight) + (right[:confidence_score].to_f * right_weight)) / total).round(4)
    end

    def merged_source(left, right)
      [left[:source], right[:source]].include?('hints+inferred') ? 'hints+inferred' : left[:source]
    end

    def round_speed(speed)
      speed&.round(2)
    end

    def normalize_visits(visits)
      Array(visits).filter_map do |visit|
        start_ts, end_ts = visit_bounds(visit)
        next if start_ts.nil? || end_ts.nil?

        { start_ts: start_ts, end_ts: end_ts }
      end
    end

    def visit_bounds(visit)
      if visit.is_a?(Hash)
        start_at = visit[:start_ts] || visit['start_ts'] || visit[:started_at] || visit['started_at']
        end_at = visit[:end_ts] || visit['end_ts'] || visit[:ended_at] || visit['ended_at']
        [start_at&.to_i, end_at&.to_i]
      else
        [visit.started_at&.to_i, visit.ended_at&.to_i]
      end
    end
  end
end
