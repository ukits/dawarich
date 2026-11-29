# frozen_string_literal: true

# One boundary for a visit and for the track on either side of it.
#
# Tracks::StationaryStops and Visits::Detection::DwellSweep both call this.
# A point is a visit or a track, never neither: the indexes partition the input.
#
# Speed is the distance between two fixes divided by the time between them.
# The stored point velocity is not used. Distance is haversine with an Earth
# radius of 6371 km. A fix decides a boundary only when its accuracy is
# present, greater than 0, and under ACCURACY_LIMIT_METERS.
#
# R is the place visit_radius when that value is positive. A place with no
# radius uses DEFAULT_PLACE_RADIUS_METERS (50). A dwell with no place uses
# the user's visit_radius_meters (default DEFAULT_RADIUS_METERS).
#
# Arrival and departure follow the same step rules as boundary_lib.visit_bounds:
# a fast step is at least 1 m/s and 5 m toward or away from the centre, and a
# slow walk is at least 0.3 m/s, 2 m per step, 3 steps, and 20 m in total,
# with at most 60 s between fixes. A fast departure still inside R counts only
# when later fixes within 60 s stay at least 5 m farther out. Another place
# within 2R that is more than 10 m closer owns the point.
class Locations::DwellBoundary
  ACCURACY_LIMIT_METERS = 30
  SPEED_METERS_PER_SECOND = 1.0
  MOVE_DELTA_METERS = 5.0
  JUMP_DISTANCE_METERS = 40.0
  GOOD_ACCURACY_METERS = 25
  MIN_GOOD_FIXES = 3
  DEFAULT_RADIUS_METERS = Tracks::StationaryStops::DEFAULT_RADIUS_METERS
  DEFAULT_PLACE_RADIUS_METERS = 50
  DEFAULT_MIN_DWELL_SECONDS = Tracks::StationaryStops::MIN_VISIT_STOP_SECONDS
  EARTH_RADIUS_M = 6_371_000.0
  SLOW_MIN_SPEED = 0.3
  SLOW_MIN_STEPS = 3
  SLOW_MIN_TOTAL_M = 20.0
  SLOW_MAX_GAP_S = 60
  SLOW_MIN_STEP_M = 2.0
  DEPARTURE_CONFIRM_S = 60
  NEIGHBOR_FACTOR = 2
  NEIGHBOR_MARGIN_M = 10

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
      radius.positive? ? radius : DEFAULT_PLACE_RADIUS_METERS
    end

    def numeric_setting(user, key, default)
      return default unless user

      raw = user.settings
      return default unless raw.is_a?(Hash) && raw.key?(key)

      value = raw[key].to_f
      value.positive? ? value : default
    end

    def distance_m(lat1, lon1, lat2, lon2)
      return 0.0 if lat1.nil? || lon1.nil? || lat2.nil? || lon2.nil?

      radians = Math::PI / 180.0
      lat_delta = (lat2 - lat1) * radians
      lon_delta = (lon2 - lon1) * radians
      haversine = (Math.sin(lat_delta / 2)**2) +
                  (Math.cos(lat1 * radians) * Math.cos(lat2 * radians) * (Math.sin(lon_delta / 2)**2))
      2 * EARTH_RADIUS_M * Math.asin(Math.sqrt(haversine))
    end

    # Points inside a visit window whose accuracy is at least the limit and
    # that sit more than the jump distance from the visit centre. The centre
    # is the median of fixes with accuracy in (0, 25] when there are at least
    # three, otherwise the place coordinates. The returned pairs are
    # [point, latitude, longitude] and nothing is written.
    def plan_jump_moves(points, place_lat:, place_lon:, jump_distance_m: JUMP_DISTANCE_METERS,
                        accuracy_limit_m: ACCURACY_LIMIT_METERS)
      rows = Array(points).select { |point| latitude_of(point) && longitude_of(point) }
      good = rows.select { |point| good_fix?(accuracy_of(point)) }
      center_lat, center_lon = jump_center(good, place_lat, place_lon)
      return [] unless center_lat && center_lon

      rows.filter_map do |point|
        accuracy = accuracy_of(point)
        next unless accuracy && accuracy >= accuracy_limit_m
        next if distance_m(latitude_of(point), longitude_of(point), center_lat, center_lon) <= jump_distance_m

        [point, center_lat, center_lon]
      end
    end

    def latitude_of(point)
      coordinate_of(point, :lat, :latitude)
    end

    def longitude_of(point)
      coordinate_of(point, :lon, :longitude)
    end

    def accuracy_of(point)
      value = point.is_a?(Hash) ? point[:accuracy] || point['accuracy'] : point.accuracy
      value&.to_f
    end

    def median(values)
      sorted = values.map(&:to_f).sort
      return if sorted.empty?

      mid = sorted.size / 2
      sorted.size.odd? ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0
    end

    private

    def coordinate_of(point, short, long)
      value = if point.is_a?(Hash)
                point[short] || point[short.to_s] || point[long] || point[long.to_s]
              elsif point.respond_to?(short)
                point.public_send(short)
              end
      value&.to_f
    end

    def good_fix?(accuracy)
      accuracy&.positive? && accuracy <= GOOD_ACCURACY_METERS
    end

    def jump_center(good, place_lat, place_lon)
      if good.size >= MIN_GOOD_FIXES
        [median(good.map { |point| latitude_of(point) }), median(good.map { |point| longitude_of(point) })]
      elsif place_lat && place_lon
        [place_lat.to_f, place_lon.to_f]
      end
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
    sample.lat && sample.lon && sample.accuracy&.positive? && sample.accuracy < accuracy_limit_m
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
    points = decision_points
    claimed = place_visits(points)
    covered = claimed.flat_map(&:indexes).to_set
    remaining = points.reject { |sample| covered.include?(sample.index) }
    claimed + placeless_visits(remaining)
  end

  def place_visits(points)
    return [] if points.empty? || places.empty?

    spans = places.flat_map do |place|
      segments_for(points, place, neighbor_places(place)).filter_map do |from, to|
        span_from_segment(points, from, to, place)
      end
    end
    exclusive_spans(spans)
  end

  def neighbor_places(place)
    places.select do |other|
      next false if other.equal?(place) || (place.id && other.id == place.id)

      distance = distance_m(place.lat, place.lon, other.lat, other.lon)
      distance.positive? && distance <= (NEIGHBOR_FACTOR * place.radius)
    end
  end

  def placeless_visits(points)
    spans = []
    cursor = 0
    while cursor < points.size
      if travel_step?(points[cursor], points[cursor + 1])
        cursor += 1
        next
      end

      center = PlaceRef.new(lat: points[cursor].lat, lon: points[cursor].lon, radius: radius_meters)
      segment = segments_for(points[cursor..], center, []).first
      if segment.nil? || segment.first != 0
        cursor += 1
        next
      end

      span = span_from_segment(points[cursor..], segment.first, segment.last, center)
      if span
        spans << span
        cursor += segment.last + 1
      else
        cursor += 1
      end
    end
    spans
  end

  def segments_for(points, place, neighbors)
    return [] if points.empty?

    dist_c = points.map { |sample| distance_m(sample.lat, sample.lon, place.lat, place.lon) }
    inside = inside_flags(points, dist_c, place, neighbors)
    flags = step_flags(points, dist_c)
    merge_segments(raw_segments(points, inside, flags), inside, flags, points, dist_c)
  end

  def inside_flags(points, dist_c, place, neighbors)
    points.each_index.map do |index|
      next false unless dist_c[index] <= place.radius

      neighbors.all? do |other|
        dist_c[index] <= distance_m(points[index].lat, points[index].lon, other.lat, other.lon) + NEIGHBOR_MARGIN_M
      end
    end
  end

  def raw_segments(points, inside, flags)
    segments = []
    cursor = 0
    while cursor < points.size
      unless inside[cursor]
        cursor += 1
        next
      end
      if cursor.positive? && arriving?(flags, cursor) && !arrival_point?(points, inside, flags, cursor)
        cursor += 1
        next
      end

      finish = cursor
      while finish + 1 < points.size && inside[finish + 1] &&
            !departing?(flags, points, flags[:dist_c], inside, finish + 1)
        finish += 1
      end
      segments << [cursor, finish]
      cursor = finish + 1
    end
    segments
  end

  # The fix that ends an approach is the arrival when the next decision fix
  # is missing, already outside R, or more than 60 s away. A fast approach
  # still waits for the first fix that is no longer closing in.
  def arrival_point?(points, inside, flags, index)
    gap_after = index + 1 >= points.size || !inside[index + 1] || flags[:gap][index + 1] > SLOW_MAX_GAP_S
    gap_after && !flags[:fast_app][index]
  end

  def arriving?(flags, step)
    flags[:fast_app][step] || flags[:slow_app][step]
  end

  def departing?(flags, points, dist_c, inside, step)
    return true if flags[:slow_away][step]
    return false unless flags[:fast_away][step]
    return true unless inside[step]

    base = dist_c[step - 1]
    cursor = step + 1
    seen = false
    limit = points[step].timestamp + DEPARTURE_CONFIRM_S
    while cursor < points.size && points[cursor].timestamp <= limit
      seen = true
      return false if dist_c[cursor] < base + move_delta_m

      cursor += 1
    end
    seen
  end

  def merge_segments(segments, inside, flags, points, dist_c)
    merged = []
    segments.each do |start_at, finish_at|
      if merged.any?
        previous_start, previous_finish = merged.last
        between = ((previous_finish + 1)...start_at)
        departed = previous_finish + 1 < inside.size &&
                   departing?(flags, points, dist_c, inside, previous_finish + 1)
        if !departed && between.all? { |index| inside[index] }
          merged[-1] = [previous_start, finish_at]
          next
        end
      end
      merged << [start_at, finish_at]
    end
    merged
  end

  def step_flags(points, dist_c)
    size = points.size
    speed = Array.new(size, 0.0)
    gap = Array.new(size, 0)
    delta = Array.new(size, 0.0)
    (1...size).each do |step|
      gap[step] = [points[step].timestamp - points[step - 1].timestamp, 1].max
      travelled = distance_m(points[step - 1].lat, points[step - 1].lon, points[step].lat, points[step].lon)
      speed[step] = travelled / gap[step]
      delta[step] = dist_c[step] - dist_c[step - 1]
    end
    fast_app = Array.new(size) { |step| step.positive? && speed[step] >= move_speed && delta[step] <= -move_delta_m }
    fast_away = Array.new(size) { |step| step.positive? && speed[step] >= move_speed && delta[step] >= move_delta_m }
    slow_app = Array.new(size, false)
    slow_away = Array.new(size, false)
    mark_slow!(speed, gap, delta, -1, slow_app)
    mark_slow!(speed, gap, delta, 1, slow_away)
    { speed: speed, gap: gap, delta: delta, dist_c: dist_c, fast_app: fast_app, fast_away: fast_away,
      slow_app: slow_app, slow_away: slow_away }
  end

  def mark_slow!(speed, gap, delta, sign, flags)
    step = 1
    while step < speed.size
      unless slow_step?(speed, gap, delta, sign, step)
        step += 1
        next
      end

      finish = step
      total = 0.0
      while finish < speed.size && slow_step?(speed, gap, delta, sign, finish)
        total += delta[finish].abs
        finish += 1
      end
      if finish - step >= SLOW_MIN_STEPS && total >= SLOW_MIN_TOTAL_M
        (step...finish).each { |index| flags[index] = true }
      end
      step = finish
    end
  end

  def slow_step?(speed, gap, delta, sign, step)
    speed[step] >= SLOW_MIN_SPEED && gap[step] <= SLOW_MAX_GAP_S && (delta[step] * sign) >= SLOW_MIN_STEP_M
  end

  def span_from_segment(points, from, to, place)
    start_ts = points[from].timestamp
    end_ts = points[to].timestamp
    return if end_ts - start_ts <= min_dwell_seconds

    span_for(dwell_indexes(points, from, to), center_lat: place.lat, center_lon: place.lon,
             radius: place.radius, place_id: place.id, start_ts: start_ts, end_ts: end_ts)
  end

  def exclusive_spans(spans)
    return spans if spans.size < 2

    owner = {}
    spans.each do |span|
      span.indexes.each do |index|
        next unless usable?(samples[index])

        current = owner[index]
        owner[index] = span if current.nil? || closer_span?(span, samples[index], current)
      end
    end
    spans.flat_map { |span| split_owned(span, owner) }
  end

  def closer_span?(candidate, sample, current)
    distance_m(sample.lat, sample.lon, candidate.center_lat, candidate.center_lon) <
      distance_m(sample.lat, sample.lon, current.center_lat, current.center_lon)
  end

  def split_owned(span, owner)
    decision = span.indexes.select { |index| usable?(samples[index]) && owner[index].equal?(span) }
    decision.sort_by! { |index| samples[index].timestamp }
    return [] if decision.empty?

    groups = decision.slice_when do |left, right|
      lost_decision_between?(span, owner, samples[left].timestamp, samples[right].timestamp)
    end
    groups.filter_map { |group| owned_span(span, group) }
  end

  def lost_decision_between?(span, owner, from_ts, to_ts)
    span.indexes.any? do |index|
      sample = samples[index]
      usable?(sample) && sample.timestamp > from_ts && sample.timestamp < to_ts && !owner[index].equal?(span)
    end
  end

  def owned_span(span, group)
    start_ts = samples[group.first].timestamp
    end_ts = samples[group.last].timestamp
    return if end_ts - start_ts <= min_dwell_seconds

    indexes = span.indexes.select { |index| samples[index].timestamp.between?(start_ts, end_ts) }
    span_for(indexes, center_lat: span.center_lat, center_lon: span.center_lon, radius: span.radius_m,
             place_id: span.place_id, start_ts: start_ts, end_ts: end_ts)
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
    VisitSpan.new(
      indexes: indexes, point_ids: indexes.filter_map { |index| samples[index].id },
      start_ts: start_ts, end_ts: end_ts, center_lat: center_lat, center_lon: center_lon,
      radius_m: radius, place_id: place_id,
      corrections: jump_corrections(indexes, start_ts, end_ts, center_lat, center_lon, place_id),
      bridged_s: bridged_seconds(indexes)
    )
  end

  def jump_corrections(_indexes, start_ts, end_ts, center_lat, center_lon, place_id)
    window = samples.select { |sample| sample.lat && sample.lon && sample.timestamp.between?(start_ts, end_ts) }
    place_lat, place_lon = jump_place_center(place_id, center_lat, center_lon)
    self.class.plan_jump_moves(window, place_lat: place_lat, place_lon: place_lon,
                               jump_distance_m: jump_distance_m, accuracy_limit_m: accuracy_limit_m)
        .each_with_object({}) do |(sample, lat, lon), corrections|
      corrections[sample.index] = { lat: lat, lon: lon }
    end
  end

  def jump_place_center(place_id, center_lat, center_lon)
    place = places.find { |candidate| candidate.id == place_id } if place_id
    [place&.lat || center_lat, place&.lon || center_lon]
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

  def travel_step?(current, nxt)
    return false unless nxt

    fast?(current, nxt) && distance_m(current.lat, current.lon, nxt.lat, nxt.lon) >= move_delta_m
  end

  def fast?(current, nxt)
    step_speed(current, nxt) >= move_speed
  end

  def step_speed(current, nxt)
    elapsed = nxt.timestamp - current.timestamp
    elapsed = 1 if elapsed < 1
    distance_m(current.lat, current.lon, nxt.lat, nxt.lon) / elapsed
  end

  def distance_m(lat1, lon1, lat2, lon2)
    self.class.distance_m(lat1, lon1, lat2, lon2)
  end
end
