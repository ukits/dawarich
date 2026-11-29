# frozen_string_literal: true

require 'rails_helper'

class ManualVisitJoinHarness
  include Tracks::Segmentation
  include Tracks::TrackBuilder

  attr_reader :user

  def initialize(user)
    @user = user
  end

  def segments_for(points)
    split_points_into_segments(points)
  end

  def time_threshold_minutes
    user.safe_settings.minutes_between_routes.to_i
  end

  def stationary_radius_meters
    Tracks::StationaryStops.radius_for(user)
  end

  def stop_thresholds
    Tracks::StationaryStops.thresholds_for(user, time_threshold_minutes * 60)
  end

  def day_boundary
    Tracks::DayBoundary.new(user)
  end
end

# The 2026-11-27 우리집 visit 16476 shape: detection keeps one more stationary
# fix than the confirmed window. That fix (483140 in the local copy) is the
# first point of the following track. Track ids are assigned on rebuild.
RSpec.describe 'manual visit track join', type: :model do
  let(:latitude) { 37.55 }
  let(:longitude) { 126.85 }
  let(:user) do
    create(:user, settings: {
             'timezone' => 'Asia/Seoul',
             'visit_radius_meters' => 50,
             'visit_min_duration_minutes' => 5,
             'minutes_between_routes' => 60
           })
  end
  let(:place) { create(:place, user: user, name: '우리집', latitude: latitude, longitude: longitude, visit_radius: 50) }
  let(:base) { Time.find_zone('Asia/Seoul').local(2026, 11, 27, 17, 0, 0).to_i }
  let(:approach) { (0..3).map { |step| point_at(step * 60, 200 - (step * 40)) } }
  let(:inside) { (0..7).map { |step| point_at(240 + (step * 60), 0) } }
  let(:departure) { (0..3).map { |step| point_at(780 + (step * 60), 80 + (step * 80)) } }
  let(:points) { approach + inside + departure }
  let(:joiner) { ManualVisitJoinHarness.new(user) }

  def east(meters)
    meters / (111_320.0 * Math.cos(latitude * Math::PI / 180.0))
  end

  def point_at(offset, meters_east)
    shifted = longitude + east(meters_east)
    create(:point, user: user, timestamp: base + offset, accuracy: 5, latitude: latitude, longitude: shifted)
  end

  def confirm_visit(started_at, ended_at)
    create(:visit, user: user, place: place, status: :confirmed, name: '우리집',
                   started_at: Time.zone.at(started_at), ended_at: Time.zone.at(ended_at),
                   duration: (ended_at - started_at) / 60)
  end

  def segments
    points.each(&:reload)
    joiner.segments_for(points.sort_by(&:timestamp))
  end

  def track_starting_after(visit)
    segment = segments.find { |row| row.first.timestamp > visit.ended_at.to_i }
    joiner.create_track_from_points(segment, 0)
  end

  before { place }

  it 'starts the next track on the stationary fix just after a shorter confirmed visit' do
    visit = confirm_visit(inside.first.timestamp, inside[-2].timestamp)

    track = track_starting_after(visit)

    expect(track.points.order(:timestamp).first).to eq(inside.last)
    expect(inside.last.reload.visit_id).to be_nil
    expect(inside[-2].reload.visit_id).to eq(visit.id)
  end

  it 'keeps the extra point on the visit when the confirmed window is one point longer' do
    visit = confirm_visit(inside.first.timestamp, departure.first.timestamp)

    track = track_starting_after(visit)

    expect(departure.first.reload.visit_id).to eq(visit.id)
    expect(track.points.order(:timestamp).first).to eq(departure.second)
    expect(visit.reload.ended_at.to_i).to eq(departure.first.timestamp)
  end

  it 'ends the previous track on the last point before a late confirmed start' do
    visit = confirm_visit(inside[2].timestamp, inside.last.timestamp)
    earlier = segments.find { |row| row.last.timestamp < visit.started_at.to_i }

    expect(earlier.last).to eq(inside[1])
    expect(inside[1].reload.visit_id).to be_nil
    expect(inside[2].reload.visit_id).to eq(visit.id)
  end

  it 'ends the previous track before a confirmed start that is earlier than detection' do
    visit = confirm_visit(approach.last.timestamp, inside.last.timestamp)
    earlier = segments.find { |row| row.last.timestamp < visit.started_at.to_i }

    expect(earlier.last).to eq(approach[-2])
    expect(approach.last.reload.visit_id).to eq(visit.id)
  end

  it 'builds no track when two confirmed visits meet with no point between them' do
    first = confirm_visit(inside.first.timestamp, inside[3].timestamp)
    second = confirm_visit(inside[4].timestamp, inside.last.timestamp)
    between = segments.select do |row|
      row.first.timestamp > first.ended_at.to_i && row.last.timestamp < second.started_at.to_i
    end

    expect(between).to be_empty
  end

  it 'builds one track for every point between two confirmed visits' do
    first = confirm_visit(inside.first.timestamp, inside[1].timestamp)
    second = confirm_visit(inside[5].timestamp, inside.last.timestamp)
    between = segments.select do |row|
      row.first.timestamp > first.ended_at.to_i && row.last.timestamp < second.started_at.to_i
    end

    expect(between.size).to eq(1)
    expect(between.first).to eq(inside[2..4])
  end

  it 'gives the single point between two confirmed visits its own track' do
    first = confirm_visit(inside.first.timestamp, inside[2].timestamp)
    second = confirm_visit(inside[4].timestamp, inside.last.timestamp)
    between = segments.find { |row| row.map(&:id) == [inside[3].id] }

    track = joiner.create_track_from_points(between, 0)

    expect(between).to eq([inside[3]])
    expect(track.points).to contain_exactly(inside[3])
    expect(inside[3].reload.track_id).to eq(track.id)
    expect(inside[3].visit_id).to be_nil
    expect(first.ended_at.to_i).to eq(inside[2].timestamp)
    expect(second.started_at.to_i).to eq(inside[4].timestamp)
  end

  it 'rejoins tracks after the confirmed times change' do
    visit = confirm_visit(inside.first.timestamp, inside.last.timestamp)

    expect do
      visit.update!(ended_at: Time.zone.at(inside[-2].timestamp), duration: 6)
    end.to have_enqueued_job(Tracks::ParallelGeneratorJob)

    expect(visit.reload.ended_at.to_i).to eq(inside[-2].timestamp)
    expect(inside.last.reload.visit_id).to be_nil
    expect(track_starting_after(visit).points.order(:timestamp).first).to eq(inside.last)
  end

  it 'leaves no point without a visit or a track on a day that has a confirmed visit' do
    confirm_visit(inside.first.timestamp, inside[-2].timestamp)
    segments.each { |segment| joiner.create_track_from_points(segment, 0) }

    expect_no_unowned_points!(user: user, date: '2026-11-27')
  end

  it 'reports a manual boundary that disagrees with detection and writes nothing' do
    visit = confirm_visit(inside.first.timestamp, inside[1].timestamp)
    ended_at = visit.ended_at
    owned = user.points.order(:id).pluck(:id, :visit_id)

    report = Locations::DwellBoundary::BoundaryDiff.report(user: user, date: '2026-11-27')

    expect(report).to include("visit=#{visit.id}", 'point_delta=', 'start_delta_s=', 'end_delta_s=', '수동 경계 불일치')
    expect(visit.reload.ended_at).to eq(ended_at)
    expect(user.points.order(:id).pluck(:id, :visit_id)).to eq(owned)
  end
end
