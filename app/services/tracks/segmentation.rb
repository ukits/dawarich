# frozen_string_literal: true

# Track segmentation logic for splitting GPS points into meaningful track segments.
#
# This module provides the core algorithm for determining where one track ends
# and another begins, based on time gaps and long stationary stops.
#
# How it works:
# 1. Analyzes consecutive GPS points to detect gaps that indicate separate journeys
# 2. Uses configurable time thresholds to identify segment boundaries
# 3. Splits large arrays of points into smaller arrays representing individual tracks
# 4. Provides utilities for handling both Point objects and hash representations
#
# Segmentation criteria:
# - Time threshold: Gap longer than X minutes indicates a new track
# - Stationary stop: Staying within the visit radius of one place for as long as a visit
#   ends a track (see Tracks::StationaryStops)
# - Visit boundaries: Points with visit_id are excluded from tracks (F20 residual of
#   fork F19). Covers short/out-of-radius manual visits StationaryStops misses.
# - Local midnight: Ends a track when the user splits tracks at midnight (see Tracks::DayBoundary)
# - Minimum segment size: Segments must have at least 2 points to form a track
#
# ❗️ Frontend Parity (see CLAUDE.md "Route Drawing Implementation")
# The maps intentionally ignore the distance threshold because haversineDistance()
# returns kilometers while the UI exposes a value in meters. That unit mismatch
# effectively disables distance-based splitting, so we mirror that behavior on the
# backend to keep server-generated tracks identical to what users see on the map.
# Stationary stops are a server-only boundary: the map does not split routes on them.
#
# The module is designed to be included in classes that need segmentation logic
# and requires the including class to implement time_threshold_minutes methods.
#
# Used by:
# - Tracks::ParallelGenerator and related jobs for splitting points during parallel track generation
# - Tracks::BoundaryDetector for cross-chunk track merging
#
# Example usage:
#   class MyTrackProcessor
#     include Tracks::Segmentation
#
#     def time_threshold_minutes; 60; end
#
#     def process_points(points)
#       segments = split_points_into_segments(points)
#       # Process each segment...
#     end
#   end
#
module Tracks::Segmentation
  extend ActiveSupport::Concern

  private

  def split_points_into_segments(points)
    return [] if points.empty?

    remember_manual_bounds(points)
    segments = []
    current_segment = []
    stationary_breaks = long_stationary_breaks(points)

    points.each_with_index do |point, index|
      # Visit-owned points never join a track. Finalize the approach segment and
      # drop the visit point so a fresh track starts on the first free point after.
      if track_excluded?(point) || stationary_breaks.include?(index)
        keep_segment(segments, current_segment)
        current_segment = []
        next
      end

      if current_segment.empty?
        current_segment = [point]
      elsif should_start_new_segment?(point, current_segment.last)
        keep_segment(segments, current_segment)
        current_segment = [point]
      else
        current_segment << point
      end
    end

    keep_segment(segments, current_segment)
    attach_orphan_track_points(points, segments, stationary_breaks)
    segments
  end

  def keep_segment(segments, segment)
    return if segment.blank?
    return if segment.size < 2 && !manual_gap_segment?(segment)

    segments << segment
  end

  def manual_gap_segment?(segment)
    segment.one? && manual_gap?(segment.first.timestamp)
  end

  # A single free fix cannot be its own linestring. Hang it on the nearest
  # track so it is not left out of both a visit and a track — but never across
  # an intervening visit or a gap larger than minutes_between_routes (F19).
  # Refused orphans stay track_id nil; we do not mint 1-point tracks for them.
  def attach_orphan_track_points(points, segments, stationary_breaks)
    return if segments.empty?

    assigned = segments.flatten
    points.each_with_index do |point, index|
      next if track_excluded?(point) || stationary_breaks.include?(index) || assigned.include?(point)

      target = segments.min_by { |segment| (segment.first.timestamp - point.timestamp).abs }
      next unless orphan_attachable?(point, target, points)

      point.timestamp < target.first.timestamp ? target.unshift(point) : target.push(point)
    end
  end

  def orphan_attachable?(point, segment, all_points)
    edge = point.timestamp < segment.first.timestamp ? segment.first : segment.last
    gap_start, gap_end = [point.timestamp.to_i, edge.timestamp.to_i].minmax
    return false if (gap_end - gap_start) > (time_threshold_minutes.to_i * 60)
    return false if visit_between_timestamps?(all_points, gap_start, gap_end)

    true
  end

  # Open interval (orphan_ts, segment_edge): a visit sitting between the
  # singleton and the target must block the glue that would span the stay.
  def visit_between_timestamps?(all_points, gap_start, gap_end)
    return false if gap_end <= gap_start

    all_points.any? do |candidate|
      next false unless point_in_visit?(candidate)

      ts = candidate.timestamp.to_i
      ts > gap_start && ts < gap_end
    end
  end

  # A manual window owns every point inside it, including one the detector
  # would have left on the track. A point outside that window stays on the
  # track even when an older visit_id still points at the visit.
  def track_excluded?(point)
    return true if manual_window?(point)
    return false if stale_manual_point?(point)

    point_in_visit?(point)
  end

  def manual_window?(point)
    timestamp = point.timestamp.to_i
    manual_locks.any? { |lock| timestamp.between?(lock[:start_ts], lock[:end_ts]) }
  end

  def stale_manual_point?(point)
    return false if manual_locks.empty? || !point_in_visit?(point)

    !manual_window?(point) && manual_locks.any? { |lock| lock[:id] && lock[:id] == point_visit_id(point) }
  end

  def point_visit_id(point)
    if point.respond_to?(:visit_id)
      point.visit_id
    elsif point.is_a?(Hash)
      point[:visit_id] || point['visit_id']
    end
  end

  def manual_gap?(timestamp)
    stamp = timestamp.to_i
    manual_gaps.any? { |from, to| stamp > from && stamp < to }
  end

  def same_manual_gap?(earlier, later)
    manual_gaps.any? do |from, to|
      earlier.timestamp.to_i > from && earlier.timestamp.to_i < to &&
        later.timestamp.to_i > from && later.timestamp.to_i < to
    end
  end

  def remember_manual_bounds(points)
    @manual_locks = manual_user ? Visits::ManualBoundary.locks_for(manual_user, points) : []
    @manual_gaps = Visits::ManualBoundary.gaps_from(manual_locks)
  end

  def manual_user
    return unless respond_to?(:user, true)

    user
  end

  def manual_locks
    @manual_locks || []
  end

  def manual_gaps
    @manual_gaps || []
  end

  def point_in_visit?(point)
    point_visit_id(point).present?
  end

  # Alias for backwards compatibility with TimeChunkProcessorJob
  alias split_points_into_segments_geocoder split_points_into_segments

  def long_stationary_breaks(points)
    samples = points.map do |point|
      next [point.timestamp, nil, nil, nil] if track_excluded?(point)

      [point.timestamp, point.lonlat&.x, point.lonlat&.y, point.try(:accuracy)]
    end

    Tracks::StationaryStops.break_indexes(samples, stop_thresholds, stationary_radius_meters, **dwell_boundary_options)
  end

  def dwell_boundary_options
    return {} unless manual_user

    options = {
      places: Locations::DwellBoundary.places_for(manual_user),
      timezone: manual_user.timezone,
      min_dwell_seconds: Locations::DwellBoundary.min_dwell_seconds_for(manual_user)
    }
    options[:locked_visits] = manual_locks if manual_locks.present?
    options
  end

  def should_start_new_segment?(current_point, previous_point)
    return false if previous_point.nil?
    return false if same_manual_gap?(previous_point, current_point)

    time_gap_exceeded?(current_point.timestamp, previous_point.timestamp) ||
      day_boundary&.crosses?(previous_point.timestamp, current_point.timestamp)
  end

  def time_gap_exceeded?(current_timestamp, previous_timestamp)
    time_diff_seconds = current_timestamp - previous_timestamp
    time_threshold_seconds = time_threshold_minutes.to_i * 60

    time_diff_seconds > time_threshold_seconds
  end

  def stationary_radius_meters
    Tracks::StationaryStops::DEFAULT_RADIUS_METERS
  end

  def stop_thresholds
    time_threshold_minutes.to_i * 60
  end

  def day_boundary
    nil
  end

  def time_threshold_minutes
    raise NotImplementedError, 'Including class must implement time_threshold_minutes'
  end
end
