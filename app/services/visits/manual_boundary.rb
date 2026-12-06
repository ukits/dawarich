# frozen_string_literal: true

# A manual visit keeps the times the user stored. Confirmed visits and visits
# whose clock the user locked (times_locked) are manual overlays.
#
# Recalculation does not move started_at or ended_at. It only puts points
# inside that window on the visit and leaves the points outside for tracks.
class Visits::ManualBoundary
  def self.realign_range!(user, start_at: nil, end_at: nil)
    return unless user

    scope = overlapping(user, start_at, end_at)
    within = timestamp_window(start_at, end_at)
    scope.find_each { |visit| realign_visit!(visit, within: within) }
  end

  def self.realign_visit!(visit, within: nil)
    return unless visit&.deleted_at.nil? && visit.started_at && visit.ended_at
    return if visit.declined?

    range = visit.started_at.to_i..visit.ended_at.to_i
    release_outside(visit, range, within)
    claim_inside(visit, range, within)
  end

  def self.locks_for(user, points)
    return [] unless user && points.present?

    timestamps = points.map { |point| point.timestamp.to_i }
    overlapping(user, Time.zone.at(timestamps.min), Time.zone.at(timestamps.max)).map { |visit| lock_for(visit) }
  end

  def self.gaps_from(locks)
    locks.sort_by { |lock| lock[:start_ts] }.each_cons(2).filter_map do |left, right|
      [left[:end_ts], right[:start_ts]] if right[:start_ts] > left[:end_ts]
    end
  end

  def self.overlapping(user, start_at, end_at)
    scope = user.visits.active.where('status = :confirmed OR times_locked = TRUE',
                                     confirmed: Visit.statuses[:confirmed])
    return scope.order(:started_at) if start_at.nil? && end_at.nil?

    from = start_at || Time.zone.at(0)
    to = end_at || Time.zone.at(10.years.from_now)
    scope.where('started_at <= ? AND ended_at >= ?', to, from).order(:started_at)
  end

  def self.lock_for(visit)
    place = visit.place
    {
      id: visit.id,
      start_ts: visit.started_at.to_i,
      end_ts: visit.ended_at.to_i,
      place_id: visit.place_id,
      center_lat: place&.latitude,
      center_lon: place&.longitude,
      radius_m: Locations::DwellBoundary.place_radius_of(place)
    }
  end

  def self.timestamp_window(start_at, end_at)
    return if start_at.nil? && end_at.nil?

    from = start_at.nil? ? 0 : start_at.to_i
    to = end_at.nil? ? 10.years.from_now.to_i : end_at.to_i
    from..to
  end

  def self.release_outside(visit, range, within)
    scope = Point.where(user_id: visit.user_id, visit_id: visit.id).where.not(timestamp: range)
    scope = scope.where(timestamp: within) if within
    scope.update_all(visit_id: nil)
  end

  def self.claim_inside(visit, range, within)
    scope = Point.where(user_id: visit.user_id, timestamp: range)
    scope = scope.where(timestamp: within) if within
    scope.where(visit_id: [nil, visit.id]).update_all(visit_id: visit.id)
    return unless visit.confirmed? || visit.times_locked?

    machine_ids = Visit.machine_detected.where(user_id: visit.user_id).select(:id)
    scope.where(visit_id: machine_ids).update_all(visit_id: visit.id)
  end

  private_class_method :timestamp_window, :release_outside, :claim_inside, :lock_for
end
