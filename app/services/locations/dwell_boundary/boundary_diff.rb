# frozen_string_literal: true

# Compares each manual visit on a local day with the dwell Locations::DwellBoundary
# would choose on its own. Prints the difference and does not write.
class Locations::DwellBoundary::BoundaryDiff
  MISMATCH = '수동 경계 불일치'

  def self.report(user:, date:)
    new(user, date).report
  end

  def initialize(user, date)
    @user = user
    @date = date
  end

  def report
    lines = ["boundary_diff date=#{date} user_id=#{user.id}"]
    visits.each { |visit| lines << line_for(visit) }
    lines.join("\n")
  end

  private

  attr_reader :user, :date

  def line_for(visit)
    detected = detected_span(visit)
    manual_from = visit.started_at.to_i
    manual_to = visit.ended_at.to_i
    manual_count = points.count { |point| point.timestamp.between?(manual_from, manual_to) }
    detected_count = detected ? detected.indexes.size : 0
    outside = outside_seconds(detected, manual_from, manual_to)
    text = format(
      'visit=%<id>s place=%<place>s point_delta=%<points>d start_delta_s=%<start>d end_delta_s=%<end>d',
      id: visit.id,
      place: visit.place_id || '-',
      points: detected_count - manual_count,
      start: (detected ? detected.start_ts : manual_from) - manual_from,
      end: (detected ? detected.end_ts : manual_to) - manual_to
    )
    outside >= min_dwell ? "#{text} #{MISMATCH}" : text
  end

  def outside_seconds(detected, manual_from, manual_to)
    return 0 unless detected

    stamps = detected.indexes.filter_map do |index|
      stamp = points[index].timestamp
      stamp unless stamp.between?(manual_from, manual_to)
    end
    return 0 if stamps.empty?

    stamps.max - stamps.min
  end

  def detected_span(visit)
    opened = Locations::DwellBoundary.partition(
      points,
      radius_meters: Locations::DwellBoundary.radius_for(user: user, place: visit.place),
      min_dwell_seconds: min_dwell,
      places: Locations::DwellBoundary.places_for(user),
      timezone: user.timezone,
      user: user
    )
    same_place = opened.visits.select { |span| visit.place_id && span.place_id == visit.place_id }
    pool = same_place.presence || opened.visits.select { |span| overlaps?(span, visit) }
    pool.max_by { |span| overlap_seconds(span, visit) }
  end

  def overlaps?(span, visit)
    span.start_ts <= visit.ended_at.to_i && span.end_ts >= visit.started_at.to_i
  end

  def overlap_seconds(span, visit)
    [span.end_ts, visit.ended_at.to_i].min - [span.start_ts, visit.started_at.to_i].max
  end

  def visits
    @visits ||= Visits::ManualBoundary.overlapping(user, day.beginning_of_day, day.end_of_day).includes(:place).to_a
  end

  def points
    @points ||= user.points.where(timestamp: point_range).order(:timestamp).to_a
  end

  def point_range
    from = [day.beginning_of_day.to_i, visits.map { |visit| visit.started_at.to_i }.min - 6.hours.to_i].min
    to = [day.end_of_day.to_i, visits.map { |visit| visit.ended_at.to_i }.max + 6.hours.to_i].max
    from..to
  end

  def day
    @day ||= (Time.find_zone(user.timezone) || Time.zone).parse(date.to_s)
  end

  def min_dwell
    @min_dwell ||= Locations::DwellBoundary.min_dwell_seconds_for(user)
  end
end
