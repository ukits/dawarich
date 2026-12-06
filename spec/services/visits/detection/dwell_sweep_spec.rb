# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Visits::Detection::DwellSweep do
  let(:policy) do
    Visits::Detection::Policy.new(
      stay_radius_m: 100, min_dwell_s: 300, min_points: 3, merge_gap_s: 900
    )
  end
  let(:base_ts) { 1_700_000_000 }
  let(:lat0) { 51.3402 }
  let(:lon0) { 12.3712 }

  def north(meters) = meters / 111_320.0
  def east(meters)  = meters / (111_320.0 * Math.cos(lat0 * Math::PI / 180))

  def pt(id, at:, dnorth: 0.0, deast: 0.0, accuracy: 10)
    Visits::Detection::CandidateLoader::Pt.new(
      id, lat0 + north(dnorth), lon0 + east(deast), at, accuracy
    )
  end

  def sweep(points)
    described_class.new(policy).call(points)
  end

  it 'groups a stay longer than the minimum into one sealed fragment' do
    points = 7.times.map { |i| pt(i + 1, at: base_ts + (i * 60), dnorth: (i % 2) * 10.0) }

    fragments = sweep(points)

    expect(fragments.size).to eq(1)
    fragment = fragments.first
    expect(fragment[:point_ids]).to eq((1..7).to_a)
    expect(fragment[:start_ts]).to eq(base_ts)
    expect(fragment[:end_ts]).to eq(base_ts + 360)
    expect(fragment[:sealed]).to be(true)
    expect(fragment[:center_lat]).to be_within(0.0002).of(lat0)
  end

  it 'does not emit a visit at or under the minimum dwell' do
    points = [pt(1, at: base_ts), pt(2, at: base_ts + 60)]

    expect(sweep(points)).to eq([])
  end

  it 'keeps a same-place reception gap inside one visit' do
    early = 3.times.map { |i| pt(i + 1, at: base_ts + (i * 60)) }
    late  = 3.times.map { |i| pt(i + 4, at: base_ts + policy.sweep_gap_s + 300 + (i * 60)) }

    fragments = sweep(early + late)

    expect(fragments.size).to eq(1)
    expect(fragments.first[:point_ids]).to eq((1..6).to_a)
  end

  it 'does not make a visit from a short stop followed by a point outside R' do
    stay = 4.times.map { |i| pt(i + 1, at: base_ts + (i * 60)) }
    away = pt(5, at: base_ts + 240, deast: 400.0)

    expect(sweep(stay + [away])).to eq([])
  end

  it 'treats a steady 1 m/s departure as travel, not a visit' do
    points = 5.times.map { |i| pt(i + 1, at: base_ts + (i * 60), deast: i * 60.0) }

    expect(sweep(points)).to eq([])
  end

  it 'produces only sub-dwell fragments for a stop-and-go city drive' do
    scenario = VisitScenarioGenerator.scenario(:drive_carving, start_time: Time.zone.at(base_ts))
    fragments = sweep(as_detection_points(scenario[:points]))

    expect(fragments).to all(satisfy { |f| (f[:end_ts] - f[:start_ts]) < policy.min_dwell_s })
  end

  it 'returns fragments ordered by start time and handles empty input' do
    points = [pt(1, at: base_ts), pt(2, at: base_ts + 5000, deast: 500.0)]

    fragments = sweep(points)

    expect(fragments.map { |f| f[:start_ts] }).to eq(fragments.map { |f| f[:start_ts] }.sort)
    expect(sweep([])).to eq([])
  end

  describe 'overlay locks' do
    let(:user) { create(:user) }
    let(:points) { 7.times.map { |i| pt(i + 1, at: base_ts + (i * 60), dnorth: (i % 2) * 10.0) } }

    # DwellBoundary re-emits locked_spans; DwellSweep must drop them so
    # detection does not re-propose tombstones / times_locked overlays (F29/F30).
    it 'does not emit a fragment swallowed by a soft-deleted suggested tombstone' do
      create(:visit, user: user, status: :suggested, deleted_at: Time.zone.at(base_ts),
                     started_at: Time.zone.at(base_ts),
                     ended_at: Time.zone.at(base_ts + 360),
                     duration: 6)

      expect(described_class.new(policy, user: user).call(points)).to eq([])
    end

    it 'does not emit a fragment swallowed by a times_locked suggested visit' do
      create(:visit, user: user, status: :suggested, times_locked: true,
                     started_at: Time.zone.at(base_ts),
                     ended_at: Time.zone.at(base_ts + 360),
                     duration: 6)

      expect(described_class.new(policy, user: user).call(points)).to eq([])
    end
  end
end


