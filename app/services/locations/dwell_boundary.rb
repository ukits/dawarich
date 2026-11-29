# frozen_string_literal: true

# One boundary for a visit and for the track on either side of it.
#
# Tracks::StationaryStops and Visits::Detection::DwellSweep both call this.
# A point is a visit or a track, never neither: the indexes partition the input.
#
# Speed is the distance between two fixes divided by the time between them.
# The stored point velocity is not used. Only fixes with accuracy under
# ACCURACY_LIMIT_METERS (or with no accuracy) decide a boundary. A worse fix
# that sits more than JUMP_DISTANCE_METERS from the visit centre is a GPS
# spike: it stays inside the visit and does not open a track.
#
# R is Places::visit_radius when that place is known, otherwise the user's
# visit_radius_meters (default DEFAULT_RADIUS_METERS).
class Locations::DwellBoundary
  ACCURACY_LIMIT_METERS = 30
  SPEED_METERS_PER_SECOND = 1.0
  MOVE_DELTA_METERS = 5.0
  JUMP_DISTANCE_METERS = 40.0
  DEFAULT_RADIUS_METERS = Tracks::StationaryStops::DEFAULT_RADIUS_METERS
  DEFAULT_MIN_DWELL_SECONDS = Tracks::StationaryStops::MIN_VISIT_STOP_SECONDS
  METERS_PER_DEGREE = 111_320.0

  Sample = Struct.new(:index, :timestamp, :lat, :lon, :accuracy, :id, keyword_init: true)
  PlaceRef = Struct.new(:id, :lat, :lon, :radius, keyword_init: true)
  VisitSpan = Struct.new(
    :indexes, :point_ids, :start_ts, :end_ts, :center_lat, :center_lon,
    :radius_m, :place_id, :corrections, :bridged_s, keyword_init: true
  )
  Partition = Struct.new(:samples, :visits, :assignments, keyword_init: true) do
    def unowned
      assignments.each_index.reject { |index| %i[visit track].include?(assignments[index]) }
    end

    def visit_indexes
      assignments.each_index.select { |index| assignments[index] == :visit }
    end

    def tracks
      runs = []
      assignments.each_with_index do |kind, index|
        next unless kind == :track

        if runs.last && runs.last[:indexes].last == index - 1
          runs.last[:indexes] << index
        else
          runs << { indexes: [index] }
        end
      end
      runs
    end
  end

  class << self
    def radius_for(user: nil, place: nil)
      place_radius = place_radius_of(place)
      return place_radius if place_radius
      return user.safe_settings.visit_radius_meters if user

      DEFAULT_RADIUS_METERS
    end

    def min_dwell_seconds_for(user)
      return DEFAULT_MIN_DWELL_SECONDS unless user

      user.safe_settings.visit_min_duration_minutes.to_i * 60
    end

    def places_for(user)
      return [] unless user

      # Place columns, not the retired points.latitude / points.longitude.
      scope = user.places.not_archived.where.not(latitude: nil).where.not(longitude: nil)
      scope.pluck(:id, :latitude, :longitude, :visit_radius) # rubocop:disable Dawarich/PointsLatLonAccess
           .map { |id, lat, lon, radius| { id: id, lat: lat.to_f, lon: lon.to_f, radius: radius.to_i } }
    end

    def partition(points, radius_meters: DEFAULT_RADIUS_METERS, min_dwell_seconds: DEFAULT_MIN_DWELL_SECONDS,
                  places: nil, timezone: nil, locked_visits: nil, user: nil)
      new(
        points,
        radius_meters: radius_meters,
        min_dwell_seconds: min_dwell_seconds,
        places: places,
        timezone: timezone || user&.timezone,
        locked_visits: locked_visits,
        accuracy_limit_m: numeric_setting(user, 'dwell_accuracy_limit_meters', ACCURACY_LIMIT_METERS),
        speed_mps: numeric_setting(user, 'dwell_move_speed_mps', SPEED_METERS_PER_SECOND),
        move_delta_m: numeric_setting(user, 'dwell_move_delta_meters', MOVE_DELTA_METERS),
        jump_distance_m: numeric_setting(user, 'dwell_jump_distance_meters', JUMP_DISTANCE_METERS)
      ).partition
    end

    def place_radius_of(place)
      return if place.nil?

      value = if place.respond_to?(:visit_radius) && !place.is_a?(Hash)
                place.visit_radius
              else
                place[:radius] || place[:visit_radius] || place['radius'] || place['visit_radius']
              end
      radius = value.to_i
      radius.positive? ? radius : nil
    end

    def numeric_setting(user, key, default)
      return default unless user

      raw = user.settings
      return default unless raw.is_a?(Hash) && raw.key?(key)

      value = raw[key].to_f
      value.positive? ? value : default
    end
  end

  def initialize(points, radius_meters:, min_dwell_seconds:, places:, timezone:, locked_visits:,
                 accuracy_limit_m:, speed_mps:, move_delta_m:, jump_distance_m:)
    @samples = coerce(points)
    @radius_meters = radius_meters.to_f
    @min_dwell_seconds = min_dwell_seconds.to_i
    @places = Array(places).filter_map { |place| place_ref(place) }
    @timezone = timezone
    @locked_visits = Array(locked_visits)
    @accuracy_limit_m = accuracy_limit_m.to_f
    @move_speed = speed_mps.to_f
    @move_delta_m = move_delta_m.to_f
    @jump_distance_m = jump_distance_m.to_f
  end

  def partition
    visits = locked_spans + detected_spans.reject { |span| overlaps_lock?(span) }
    visits = remove_points_between_locks(visits)
    visits = visits.flat_map { |visit| split_at_midnight(visit) }
    Partition.new(samples: samples, visits: visits, assignments: assign(visits))
  end

  private

  attr_reader :samples, :radius_meters, :min_dwell_seconds, :places, :timezone, :locked_visits,
              :accuracy_limit_m, :move_speed, :move_delta_m, :jump_distance_m

  def coerce(points)
    Array(points).each_with_index.map { |item, index| sample_from(item, index) }
  end

  def sample_from(item, index)
    if item.is_a?(Array)
      timestamp, lon, lat, accuracy = item
      return Sample.new(index: index, timestamp: timestamp.to_i, lat: lat&.to_f, lon: lon&.to_f,
                        accuracy: accuracy&.to_f, id: nil)
    end

    Sample.new(
      index: index,
      timestamp: read(item, :timestamp).to_i,
      lat: read(item, :lat)&.to_f,
      lon: read(item, :lon)&.to_f,
      accuracy: read(item, :accuracy)&.to_f,
      id: read(item, :id)
    )
  end

  def read(item, key)
    item.respond_to?(key) ? item.public_send(key) : item[key]
  end

  def place_ref(place)
    radius = self.class.place_radius_of(place)
    lat = place.respond_to?(:lat) && !place.is_a?(Hash) ? place.lat : place[:lat] || place['lat']
    lon = place.respond_to?(:lon) && !place.is_a?(Hash) ? place.lon : place[:lon] || place['lon']
    lat ||= place.latitude if place.respond_to?(:latitude)
    lon ||= place.longitude if place.respond_to?(:longitude)
    return if lat.nil? || lon.nil? || radius.nil?

    PlaceRef.new(id: place.respond_to?(:id) ? place.id : place[:id], lat: lat.to_f, lon: lon.to_f, radius: radius)
  end

  def decision_points
    @decision_points ||= samples.select do |sample|
      usable?(sample) && !locked?(sample) && !held_by_confirmed_place?(sample)
    end
  end

  def usable?(sample)
    sample.lat && sample.lon && (sample.accuracy.nil? || sample.accuracy < accuracy_limit_m)
  end

  def locked?(sample)
    locked_visits.any? { |visit| sample.timestamp.between?(lock_start(visit), lock_end(visit)) }
  end

  # A confirmed stay keeps the points that are still inside its place. Recalculation
  # does not open another visit there until the points have left that radius.
  def held_by_confirmed_place?(sample)
    locked_visits.any? do |visit|
      place = lock_place(visit)
      next false unless place
      next false if sample.timestamp.between?(lock_start(visit), lock_end(visit))
      next false unless distance_m(sample.lat, sample.lon, place.lat, place.lon) <= place.radius

      between = samples.select do |other|
        usable?(other) && other.timestamp.between?([sample.timestamp, lock_start(visit)].min,
                                                   [sample.timestamp, lock_end(visit)].max)
      end
      between.none? { |other| distance_m(other.lat, other.lon, place.lat, place.lon) > place.radius }
    end
  end

  def lock_place(visit)
    if visit[:place_id]
      found = places.find { |candidate| candidate.id == visit[:place_id] }
      return found if found
    end
    return if visit[:center_lat].nil? || visit[:center_lon].nil?

    PlaceRef.new(id: visit[:place_id], lat: visit[:center_lat].to_f, lon: visit[:center_lon].to_f,
                 radius: (visit[:radius_m] || radius_meters).to_f)
  end

  def lock_start(visit)
    (visit[:start_ts] || visit.started_at).to_i
  end

  def lock_end(visit)
    value = visit[:end_ts] || visit.ended_at
    value.to_i
  end

  # A detected dwell that overlaps a manual window is that same stay. The
  # stored window is already a visit, and the points outside it belong to
  # the track that joins the window. A stop that does not touch a window
  # stays a visit.
  def overlaps_lock?(span)
    locked_visits.any? do |visit|
      span.start_ts <= lock_end(visit) && span.end_ts >= lock_start(visit)
    end
  end

  # Points strictly between two manual windows are one track. A detected
  # dwell there would open a hole, or a second suggested visit.
  def remove_points_between_locks(visits)
    gaps = gaps_between_locks
    return visits if gaps.empty?

    visits.filter_map { |visit| visit_without_gaps(visit, gaps) }
  end

  def gaps_between_locks
    locked_visits.sort_by { |visit| lock_start(visit) }.each_cons(2).filter_map do |left, right|
      from = lock_end(left)
      to = lock_start(right)
      [from, to] if to > from
    end
  end

  def visit_without_gaps(visit, gaps)
    kept = visit.indexes.reject { |index| between_locks?(samples[index].timestamp, gaps) }
    return if kept.empty?
    return visit if kept == visit.indexes

    visit.dup.tap do |copy|
      copy.indexes = kept
      copy.point_ids = kept.filter_map { |index| samples[index].id }
      copy.start_ts = samples[kept.first].timestamp
      copy.end_ts = samples[kept.last].timestamp
      copy.corrections = (visit.corrections || {}).slice(*kept)
      copy.bridged_s = bridged_seconds(kept)
    end
  end

  def between_locks?(timestamp, gaps)
    gaps.any? { |from, to| timestamp > from && timestamp < to }
  end

  def locked_spans
    locked_visits.filter_map do |visit|
      indexes = samples.each_index.select do |index|
        samples[index].timestamp.between?(lock_start(visit), lock_end(visit))
      end
      next if indexes.empty?

      span_for(indexes, center_lat: visit[:center_lat], center_lon: visit[:center_lon],
               radius: visit[:radius_m] || radius_meters, place_id: visit[:place_id],
               start_ts: lock_start(visit), end_ts: lock_end(visit))
    end
  end

  def detected_spans
    spans = []
    position = 0
    points = decision_points
    while position < points.size
      opened = open_visit(points, position)
      if opened
        spans << opened[:visit] if opened[:visit]
        position = opened[:skip_to]
      else
        position += 1
      end
    end
    spans
  end

  def open_visit(points, position)
    point = points[position]
    nxt = points[position + 1]
    place = match_place(point)

    if place
      return if approaching?(point, nxt, place)

      consume(points, position, place)
    elsif !travel_step?(point, nxt)
      consume(points, position, PlaceRef.new(lat: point.lat, lon: point.lon, radius: radius_meters))
    end
  end

  def consume(points, start_pos, center)
    pos = advance_approach(points, start_pos, center)
    return unless inside?(points[pos], center)

    last = walk_dwell(points, pos, center)
    start_point = points[pos]
    end_point = points[last]
    skip_to = last + 1
    return { skip_to: skip_to } if end_point.timestamp - start_point.timestamp <= min_dwell_seconds

    indexes = dwell_indexes(points, pos, last)
    { visit: span_for(indexes, center_lat: center.lat, center_lon: center.lon, radius: center.radius,
                      place_id: center.id, start_ts: start_point.timestamp, end_ts: end_point.timestamp),
      skip_to: skip_to }
  end

  def advance_approach(points, pos, center)
    while pos + 1 < points.size && inside?(points[pos + 1],
                                           center) && approaching?(points[pos], points[pos + 1], center)
      pos += 1
    end
    pos
  end

  def walk_dwell(points, pos, center)
    last = pos
    cursor = pos
    while cursor + 1 < points.size
      current = points[cursor]
      nxt = points[cursor + 1]
      break if departing?(current, nxt, center) || !inside?(nxt, center)

      last = cursor + 1
      cursor += 1
    end
    last
  end

  def dwell_indexes(points, pos, last)
    start_ts = points[pos].timestamp
    end_ts = points[last].timestamp
    chosen = points[pos..last].map(&:index)
    samples.each do |sample|
      next if chosen.include?(sample.index)
      next unless sample.timestamp.between?(start_ts, end_ts)
      next if usable?(sample)

      chosen << sample.index
    end
    chosen.sort
  end

  def span_for(indexes, center_lat:, center_lon:, radius:, place_id:, start_ts:, end_ts:)
    corrections = jump_corrections(indexes, center_lat, center_lon)
    VisitSpan.new(
      indexes: indexes, point_ids: indexes.filter_map { |index| samples[index].id },
      start_ts: start_ts, end_ts: end_ts, center_lat: center_lat, center_lon: center_lon,
      radius_m: radius, place_id: place_id, corrections: corrections, bridged_s: bridged_seconds(indexes)
    )
  end

  def jump_corrections(indexes, center_lat, center_lon)
    indexes.each_with_object({}) do |index, corrections|
      sample = samples[index]
      next if sample.accuracy.nil? || sample.accuracy < accuracy_limit_m
      next if distance_m(sample.lat, sample.lon, center_lat, center_lon) <= jump_distance_m

      corrected = weighted_neighbor_fix(index)
      corrections[index] = corrected if corrected
    end
  end

  def weighted_neighbor_fix(index)
    neighbors = [previous_usable(index), next_usable(index)].compact
    return if neighbors.empty?

    weight = neighbors.sum { |sample| accuracy_weight(sample) }
    return if weight <= 0

    {
      lat: neighbors.sum { |sample| accuracy_weight(sample) * sample.lat } / weight,
      lon: neighbors.sum { |sample| accuracy_weight(sample) * sample.lon } / weight
    }
  end

  def accuracy_weight(sample)
    accuracy = sample.accuracy.to_f
    accuracy = 1.0 if accuracy <= 0
    1.0 / (accuracy**2)
  end

  def previous_usable(index)
    cursor = index - 1
    cursor -= 1 while cursor >= 0 && !usable?(samples[cursor])
    samples[cursor] if cursor >= 0
  end

  def next_usable(index)
    cursor = index + 1
    cursor += 1 while cursor < samples.size && !usable?(samples[cursor])
    samples[cursor] if cursor < samples.size
  end

  def bridged_seconds(indexes)
    indexes.each_cons(2).sum do |left, right|
      gap = samples[right].timestamp - samples[left].timestamp
      gap > 60 ? gap : 0
    end
  end

  def split_at_midnight(visit)
    return [visit] if timezone.blank?

    zone = Time.find_zone(timezone.to_s)
    return [visit] unless zone

    groups = visit.indexes.group_by { |index| zone.at(samples[index].timestamp).to_date }
    return [visit] if groups.size < 2

    dates = groups.keys.sort
    dates.map { |date| midnight_part(visit, groups[date].sort, date, dates, zone) }
  end

  def midnight_part(visit, indexes, date, dates, zone)
    day_start = zone.local(date.year, date.month, date.day).beginning_of_day.to_i
    day_end = zone.local(date.year, date.month, date.day).end_of_day.to_i
    start_ts = date == dates.first ? samples[indexes.first].timestamp : day_start
    end_ts = date == dates.last ? samples[indexes.last].timestamp : day_end
    visit.dup.tap do |part|
      part.indexes = indexes
      part.point_ids = indexes.filter_map { |index| samples[index].id }
      part.start_ts = start_ts
      part.end_ts = end_ts
      part.corrections = visit.corrections.slice(*indexes)
      part.bridged_s = bridged_seconds(indexes)
    end
  end

  def assign(visits)
    owned = visits.flat_map(&:indexes).to_set
    samples.map { |sample| owned.include?(sample.index) ? :visit : :track }
  end

  def match_place(sample)
    places.select { |place| distance_m(sample.lat, sample.lon, place.lat, place.lon) <= place.radius }
          .min_by { |place| distance_m(sample.lat, sample.lon, place.lat, place.lon) }
  end

  def inside?(sample, center)
    distance_m(sample.lat, sample.lon, center.lat, center.lon) <= center.radius
  end

  def approaching?(current, nxt, center)
    return false unless nxt

    closer = distance_m(nxt.lat, nxt.lon, center.lat, center.lon) <=
             distance_m(current.lat, current.lon, center.lat, center.lon) - move_delta_m
    fast?(current, nxt) && closer
  end

  def departing?(current, nxt, center)
    farther = distance_m(nxt.lat, nxt.lon, center.lat, center.lon) >=
              distance_m(current.lat, current.lon, center.lat, center.lon) + move_delta_m
    fast?(current, nxt) && farther
  end

  def travel_step?(current, nxt)
    return false unless nxt

    fast?(current, nxt) && distance_m(current.lat, current.lon, nxt.lat, nxt.lon) >= move_delta_m
  end

  def fast?(current, nxt)
    step_speed(current, nxt) >= move_speed
  end

  def step_speed(current, nxt)
    elapsed = nxt.timestamp - current.timestamp
    return 0.0 if elapsed <= 0

    distance_m(current.lat, current.lon, nxt.lat, nxt.lon) / elapsed
  end

  def distance_m(lat1, lon1, lat2, lon2)
    return 0.0 if lat1.nil? || lon1.nil? || lat2.nil? || lon2.nil?

    mean_lat = ((lat1 + lat2) / 2.0) * Math::PI / 180.0
    east = (lon2 - lon1) * METERS_PER_DEGREE * Math.cos(mean_lat)
    north = (lat2 - lat1) * METERS_PER_DEGREE
    Math.sqrt((east**2) + (north**2))
  end
end
