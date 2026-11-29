# frozen_string_literal: true

# Moves a GPS spike onto the visit centre and puts the measured coordinates
# back when that visit is deleted.
#
# The original fix is the GeoJSON position already stored on the point,
# raw_data.geometry.coordinates as [longitude, latitude]. That array is left
# untouched. A point with no such array gets one, holding the coordinates
# from before the move, and no other key is added.
class Locations::DwellBoundary::JumpMover
  ORIGINAL_KEY = 'raw_data.geometry.coordinates'

  class << self
    def apply!(visit)
      return { moved: [], added_key: [] } unless visit&.started_at && visit.ended_at

      place = visit.place
      points = Point.where(user_id: visit.user_id, timestamp: visit.started_at.to_i..visit.ended_at.to_i)
                    .where.not(lonlat: nil).to_a
      added = []
      moved = []
      Locations::DwellBoundary.plan_jump_moves(points, place_lat: place&.latitude, place_lon: place&.longitude)
                              .each do |point, latitude, longitude|
        added << point.id if remember_original!(point) == :added
        point.update_columns(lonlat: wkt(longitude, latitude))
        moved << point.id
      end
      { moved: moved, added_key: added }
    end

    def restore!(visit)
      return [] unless visit

      restored = []
      Point.where(visit_id: visit.id).find_each do |point|
        coords = stored_coordinates(point.raw_data)
        accuracy = point.accuracy
        next unless coords && accuracy && accuracy >= Locations::DwellBoundary::ACCURACY_LIMIT_METERS
        next if Locations::DwellBoundary.distance_m(point.lat, point.lon, coords[1], coords[0]) <= 1

        point.update_columns(lonlat: wkt(coords[0], coords[1]))
        restored << point.id
      end
      restored
    end

    def stored_coordinates(raw)
      return unless raw.is_a?(Hash)

      coords = raw.dig('geometry', 'coordinates')
      return unless coords.is_a?(Array) && coords.size >= 2

      longitude = numeric(coords[0])
      latitude = numeric(coords[1])
      [longitude, latitude] if longitude && latitude
    end

    private

    def remember_original!(point)
      return :kept if stored_coordinates(point.raw_data)

      data = point.raw_data.is_a?(Hash) ? JSON.parse(point.raw_data.to_json) : {}
      geometry = data['geometry'].is_a?(Hash) ? data['geometry'] : {}
      geometry['type'] ||= 'Point'
      geometry['coordinates'] = [point.lon.to_f, point.lat.to_f]
      data['geometry'] = geometry
      data['type'] ||= 'Feature'
      point.update_columns(raw_data: data)
      :added
    end

    def wkt(longitude, latitude)
      "POINT(#{longitude.to_f.round(8)} #{latitude.to_f.round(8)})"
    end

    def numeric(value)
      Float(value)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
