# frozen_string_literal: true

# Points on one local day that have neither visit_id nor track_id.
# Locations::DwellBoundary is supposed to make this set empty after visit
# detection and track rebuild have both run for that day.
class Locations::DwellBoundary::Coverage
  def self.gaps(user:, date:)
    zone = Time.find_zone(user.timezone) || Time.zone
    day = zone.parse(date.to_s)
    range = day.beginning_of_day.to_i..day.end_of_day.to_i

    user.points.where(timestamp: range, visit_id: nil, track_id: nil).order(:timestamp)
  end

  def self.report(user:, date:)
    rows = gaps(user: user, date: date).to_a
    lines = ["unowned=#{rows.size} date=#{date} user_id=#{user.id}"]
    rows.each { |point| lines << point_line(user, point) }
    lines.join("\n")
  end

  def self.point_line(user, point)
    previous_visit = neighbor_visit(user, point, :before)
    next_visit = neighbor_visit(user, point, :after)
    previous_track = neighbor_track(user, point, :before)
    next_track = neighbor_track(user, point, :after)

    format(
      'point id=%<id>s ts=%<ts>s lat=%<lat>s lon=%<lon>s ' \
      'prev_visit=%<prev_visit>s next_visit=%<next_visit>s ' \
      'prev_track=%<prev_track>s next_track=%<next_track>s',
      id: point.id, ts: point.timestamp, lat: point.lat, lon: point.lon,
      prev_visit: bounds(previous_visit), next_visit: bounds(next_visit),
      prev_track: bounds(previous_track), next_track: bounds(next_track)
    )
  end

  def self.neighbor_visit(user, point, side)
    scope = user.visits.where(deleted_at: nil)
    if side == :before
      scope.where(ended_at: ..Time.zone.at(point.timestamp)).order(ended_at: :desc).first
    else
      scope.where(started_at: Time.zone.at(point.timestamp)..).order(:started_at).first
    end
  end

  def self.neighbor_track(user, point, side)
    moment = Time.zone.at(point.timestamp)
    if side == :before
      user.tracks.where(end_at: ..moment).order(end_at: :desc).first
    else
      user.tracks.where(start_at: moment..).order(:start_at).first
    end
  end

  def self.bounds(record)
    return '-' unless record
    return "#{record.id}@#{record.started_at.to_i}..#{record.ended_at.to_i}" if record.respond_to?(:started_at)
    return "#{record.id}@#{record.start_at.to_i}..#{record.end_at.to_i}" if record.respond_to?(:start_at)

    record.id.to_s
  end
end
