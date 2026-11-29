# frozen_string_literal: true

module Timeline
  module VisitEntries
    def build_visit_entry(visit, date: nil)
      entry = {
        type: 'visit',
        visit_id: visit.id,
        name: visit.display_name,
        editable_name: visit.name,
        status: visit.status,
        confidence_band: visit.confidence_band,
        place_id: visit.place_id,
        center: point_center_for(visit),
        point_count: point_count_for(visit),
        **connected_track_for(visit),
        tags: build_tags(visit.place),
        started_at: visit.started_at.iso8601,
        ended_at: visit.ended_at.iso8601,
        duration: visit.duration,
        place: visit.place ? build_place(visit.place) : nil,
        area: visit.area ? build_area(visit.area) : nil,
        local_timezone: local_timezone_for(visit)
      }

      entry[:suggested_places] = build_suggested_places(visit) if visit.suggested?
      entry.merge!(visit_day_part(visit, date)) if date

      entry
    end

    private

    def local_timezone_for(visit)
      return @local_timezones[[:visit, visit.id]] if @local_timezones

      Timezones::Lookup.call(visit: visit_location(visit))[:visit]
    end

    # The location the entry itself shows, so a visit a privacy zone hides
    # does not give its zone away either.
    def visit_location(visit)
      location = if visit.place then [visit.place.lon, visit.place.lat]
                 elsif visit.area then [visit.area.longitude.to_f, visit.area.latitude.to_f]
                 else point_center_for(visit)&.values_at(:lng, :lat)
                 end
      location unless location.nil? || @privacy_zone_masker&.in_zone?(*location)
    end

    def connected_track_for(visit)
      @connected_tracks = connected_tracks_for([visit.id]) if @connected_tracks.nil?
      @connected_tracks[visit.id] || { track_id: nil, track_visit_count: nil }
    end

    # shortcut: a visit on several tracks shows the one with the most of its
    # points, then the lowest id, when the name should list every track.
    def connected_tracks_for(visit_ids)
      ids = Array(visit_ids).compact
      return {} if ids.empty?

      chosen = {}
      Point.where(user_id: user.id, visit_id: ids).where.not(track_id: nil).group(:visit_id, :track_id).count
           .each do |(visit_id, track_id), points|
        current = chosen[visit_id]
        next if current && (points < current[:points] || (points == current[:points] && track_id > current[:track_id]))

        chosen[visit_id] = { track_id:, points: }
      end

      track_ids = chosen.values.map { |row| row[:track_id] }
      return {} if track_ids.empty?

      counts = Point.where(user_id: user.id, track_id: track_ids).where.not(visit_id: nil)
                    .group(:track_id).distinct.count(:visit_id)
      chosen.transform_values do |row|
        { track_id: row[:track_id], track_visit_count: counts[row[:track_id]].to_i }
      end
    end

    def point_count_for(visit)
      assoc = visit.association(:points)
      return assoc.target.length if assoc.loaded?
      return @visit_point_counts.fetch(visit.id, 0) if @visit_point_counts

      visit.points.count
    end

    def visit_day_part(visit, date)
      start_day = visit.started_at.in_time_zone(timezone).to_date
      return { continuation_of_date: nil, day_duration: nil } if date == start_day

      share = TrackDayShares.shares_between(visit.started_at, visit.ended_at, timezone).fetch(date, 0.0)
      {
        continuation_of_date: start_day.to_s,
        day_duration: (visit.duration * share).round,
        day_started_at: date.in_time_zone(timezone).beginning_of_day.iso8601
      }
    end

    def build_area(area)
      {
        id: area.id,
        name: area.name,
        **visible_coordinates(area.latitude.to_f, area.longitude.to_f),
        radius: area.radius
      }
    end

    def build_tags(place)
      return [] unless place

      place.tags.map { |t| { id: t.id, name: t.name, icon: t.icon, color: t.color } }
    end

    def build_suggested_places(visit)
      seen = {}

      if visit.place.present?
        key = visit.place.name.to_s.strip.downcase
        unless key.empty?
          seen[key] = { id: visit.place.id, name: visit.place.name,
                        **visible_coordinates(visit.place.lat, visit.place.lon) }
        end
      end

      visit.suggested_places.each do |p|
        key = p.name.to_s.strip.downcase
        next if key.empty?

        seen[key] ||= { id: p.id, name: p.name, **visible_coordinates(p.lat, p.lon) }
      end

      seen.values
    end

    def build_place(place)
      {
        name: place.name,
        **visible_coordinates(place.lat, place.lon),
        city: place.city,
        country: place.country,
        visit_radius: place.visit_radius
      }
    end

    def visible_coordinates(lat, lng)
      return { lat: nil, lng: nil } if @privacy_zone_masker.in_zone?(lng, lat)

      { lat:, lng: }
    end

    def needs_point_center?(visit)
      visit.place.nil? && visit.area.nil?
    end

    def point_center_for(visit)
      return unless needs_point_center?(visit)
      return @visit_point_centers[visit.id] if @visit_point_centers

      Visits::PointCenters.new(user, visit_ids: [visit.id], privacy_zone_masker: @privacy_zone_masker).call[visit.id]
    end
  end
end
