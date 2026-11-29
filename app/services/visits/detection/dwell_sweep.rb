# frozen_string_literal: true

module Visits
  module Detection
    # Single-pass dwell sweep over time-ordered points (the v2 detector core).
    # Emits EVERY colocated run as a fragment — including runs far below the
    # minimum dwell — because what a short run *means* is decided later:
    # GapBridger may bridge across silence and StayAssembler applies the
    # dwell/point-count filters after merging.
    class DwellSweep
      def initialize(policy, user: nil, places: nil, timezone: nil, locked_visits: nil)
        @policy = policy
        @user = user
        @places = places
        @timezone = timezone
        @locked_visits = locked_visits
      end

      def call(points)
        Locations::DwellBoundary.partition(
          points,
          radius_meters: policy.stay_radius_m,
          min_dwell_seconds: policy.min_dwell_s,
          places: places || (user && Locations::DwellBoundary.places_for(user)),
          timezone: timezone || user&.timezone,
          locked_visits: locked_visits || confirmed_visits(points),
          user: user
        ).visits.map { |visit| fragment(visit, points) }
      end

      private

      attr_reader :policy, :user, :places, :timezone, :locked_visits

      def confirmed_visits(points)
        return [] unless user && points.any?

        from = points.map(&:timestamp).min
        to = points.map(&:timestamp).max
        user.visits.confirmed.where('started_at <= ? AND ended_at >= ?', Time.zone.at(to), Time.zone.at(from))
            .map { |visit| { start_ts: visit.started_at.to_i, end_ts: visit.ended_at.to_i, place_id: visit.place_id } }
      end

      def fragment(visit, points)
        members = visit.indexes.filter_map { |index| points[index] }
        first = members.first
        last = members.last

        {
          point_ids: visit.point_ids,
          start_ts: visit.start_ts,
          end_ts: visit.end_ts,
          center_lat: visit.center_lat,
          center_lon: visit.center_lon,
          first_fix: first ? [first.lat, first.lon] : [visit.center_lat, visit.center_lon],
          last_fix: last ? [last.lat, last.lon] : [visit.center_lat, visit.center_lon],
          count: visit.indexes.size,
          bridged_s: visit.bridged_s,
          sealed: true,
          corrections: visit.corrections
        }
      end
    end
  end
end
