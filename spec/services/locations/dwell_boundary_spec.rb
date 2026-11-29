# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Locations::DwellBoundary do
  let(:lat0) { 37.5 }
  let(:lon0) { 127.0 }
  let(:base) { 1_700_000_000 }
  let(:place) { { id: 7, lat: lat0, lon: lon0, radius: 100 } }

  def north(meters) = meters / 111_320.0
  def east(meters) = meters / (111_320.0 * Math.cos(lat0 * Math::PI / 180))

  def fix(at, dnorth: 0.0, deast: 0.0, accuracy: 5, id: nil)
    {
      id: id,
      timestamp: at,
      lat: lat0 + north(dnorth),
      lon: lon0 + east(deast),
      accuracy: accuracy
    }
  end

  def partition(points, **options)
    described_class.partition(points, places: [place], radius_meters: 100, min_dwell_seconds: 300, **options)
  end

  def kinds(result)
    result.assignments
  end

  it 'starts the visit at the first inside point after the approach has stopped' do
    points = [
      fix(base, deast: 300),
      fix(base + 10, deast: 150),
      fix(base + 20, deast: 80),
      fix(base + 30, deast: 40),
      fix(base + 40, deast: 20),
      fix(base + 50, deast: 12)
    ] + (1..12).map { |minute| fix(base + 50 + (minute * 60), deast: 12) }

    result = partition(points)

    expect_dwell_coverage!(result)
    expect(kinds(result)[0, 6]).to all(eq(:track))
    expect(kinds(result).drop(6)).to all(eq(:visit))
    expect(result.visits.first.start_ts).to eq(base + 110)
    expect(result.visits.first.place_id).to eq(7)
  end

  it 'ends a visit on a slow walk of three steps that cover at least 20 m' do
    stay = (0..6).map { |minute| fix(base + (minute * 60)) }
    walk = [fix(base + 380, deast: 8), fix(base + 400, deast: 16), fix(base + 420, deast: 24)]

    result = partition(stay + walk)

    expect_dwell_coverage!(result)
    expect(kinds(result)[0, 7]).to all(eq(:visit))
    expect(kinds(result).drop(7)).to all(eq(:track))
    expect(result.visits.first.end_ts).to eq(base + 360)
  end

  it 'does not treat one fast step inside R as a departure when the next minute comes back' do
    stay = (0..6).map { |minute| fix(base + (minute * 60)) }
    blip = fix(base + 370, deast: 20)
    back = (0..6).map { |minute| fix(base + 400 + (minute * 60)) }

    result = partition(stay + [blip] + back)

    expect_dwell_coverage!(result)
    expect(result.visits.size).to eq(1)
    expect(result.tracks).to be_empty
    expect(result.visits.first.end_ts).to eq(back.last[:timestamp])
  end

  it 'keeps a fast step inside R in the visit when nothing follows within 60 seconds' do
    stay = (0..6).map { |minute| fix(base + (minute * 60)) }
    last = fix(base + 370, deast: 20)

    result = partition(stay + [last])

    expect_dwell_coverage!(result)
    expect(result.tracks).to be_empty
    expect(result.visits.first.end_ts).to eq(base + 370)
  end

  it 'ends the visit immediately when the next fix is already outside R' do
    stay = (0..6).map { |minute| fix(base + (minute * 60)) }
    leave = fix(base + 370, deast: 250)

    result = partition(stay + [leave])

    expect_dwell_coverage!(result)
    expect(result.visits.first.end_ts).to eq(base + 360)
    expect(kinds(result).last).to eq(:track)
  end

  it 'leaves a point to the neighbour that is more than 10 m closer' do
    neighbour = { id: 8, lat: lat0, lon: lon0 + east(80), radius: 50 }
    near_neighbour = (0..6).map { |minute| fix(base + (minute * 60), deast: 46) }

    result = partition(near_neighbour, places: [place.merge(radius: 50), neighbour])

    expect_dwell_coverage!(result)
    expect(result.visits.size).to eq(1)
    expect(result.visits.first.place_id).to eq(8)
  end

  it 'keeps the current place when the neighbour is closer by 10 m or less' do
    neighbour = { id: 8, lat: lat0, lon: lon0 + east(80), radius: 50 }
    near_here = (0..6).map { |minute| fix(base + (minute * 60), deast: 30) }

    result = partition(near_here, places: [place.merge(radius: 50), neighbour])

    expect_dwell_coverage!(result)
    expect(result.visits.size).to eq(1)
    expect(result.visits.first.place_id).to eq(7)
  end

  it 'ignores fixes whose accuracy is missing or not positive' do
    zeros = (0..6).map { |minute| fix(base + (minute * 60), accuracy: 0) }
    stay = (0..6).map { |minute| fix(base + (minute * 60)) }
    missing = fix(base + 30, deast: 500, accuracy: nil)

    expect(partition(zeros).visits).to be_empty
    result = partition(stay + [missing])
    expect_dwell_coverage!(result)
    expect(result.visits.size).to eq(1)
    expect(result.tracks).to be_empty
    expect(result.visits.first.indexes).to include(stay.size)
  end

  it 'uses 50 m for a place that has no visit radius' do
    inside = (0..6).map { |minute| fix(base + (minute * 60), deast: 40) }
    outside = fix(base + 420, deast: 70)

    result = partition(inside + [outside], places: [{ id: 3, lat: lat0, lon: lon0, radius: nil }])

    expect_dwell_coverage!(result)
    expect(kinds(result)[0, 7]).to all(eq(:visit))
    expect(kinds(result).last).to eq(:track)
  end

  it 'keeps the walk to a car 80 m away inside the visit and starts the track at the drive' do
    stay = (0..6).map { |minute| fix(base + (minute * 60)) }
    walk = [fix(base + 420, deast: 40), fix(base + 520, deast: 80)]
    drive = [fix(base + 530, deast: 200)]

    result = partition(stay + walk + drive)

    expect_dwell_coverage!(result)
    expect(kinds(result)[0, 8]).to all(eq(:visit))
    expect(kinds(result).last).to eq(:track)
  end

  it 'does not stitch a return into the same visit' do
    home = (0..10).map { |minute| fix(base + (minute * 60)) }
    away = [fix(base + 700, deast: 110), fix(base + 740, deast: 120)]
    back = [fix(base + 780, deast: 40), fix(base + 800, deast: 5)]
    again = (1..10).map { |minute| fix(base + 800 + (minute * 60), deast: 5) }

    result = partition(home + away + back + again)

    expect_dwell_coverage!(result)
    expect(result.visits.size).to eq(2)
    expect(result.tracks.size).to eq(1)
    expect(kinds(result)[11, 2]).to eq(%i[track track])
    expect(result.visits.first.end_ts).to be < result.visits.last.start_ts
  end

  it 'keeps a five minute pause on the track and makes a six minute pause a visit' do
    short = [
      fix(base, deast: 0),
      fix(base + 20, deast: 400),
      fix(base + 20 + 300, deast: 400),
      fix(base + 20 + 310, deast: 700)
    ]
    long = [
      fix(base, deast: 0),
      fix(base + 20, deast: 400),
      fix(base + 20 + 360, deast: 400),
      fix(base + 20 + 370, deast: 700)
    ]

    short_result = partition(short)
    long_result = partition(long)

    expect_dwell_coverage!(short_result)
    expect_dwell_coverage!(long_result)
    expect(short_result.visits).to be_empty
    expect(short_result.tracks.size).to eq(1)
    expect(long_result.visits.size).to eq(1)
    expect(kinds(long_result)).to eq(%i[track visit visit track])
  end

  it 'keeps four inaccurate spikes inside the visit and does not write the measured coordinates' do
    original = []
    points = (0..8).map { |minute| fix(base + (minute * 60), id: minute + 1) }
    spikes = 4.times.map do |offset|
      point = fix(base + 120 + offset, deast: 80, accuracy: 100, id: 100 + offset)
      original << point[:lat]
      point
    end
    points.insert(3, *spikes)

    result = partition(points)

    expect_dwell_coverage!(result)
    expect(result.visits.size).to eq(1)
    expect(result.tracks).to be_empty
    expect(result.visits.first.indexes).to include(3, 4, 5, 6)
    expect(spikes.map { |point| point[:lat] }).to eq(original)
    correction = result.visits.first.corrections[3]
    expect(correction[:lat]).to be_within(1e-6).of(lat0)
    expect(correction[:lon]).to be_within(1e-6).of(lon0)
  end

  it 'treats a 30 minute reception gap at the same place as one visit' do
    early = [fix(base), fix(base + 60), fix(base + 120)]
    late = [fix(base + 120 + (30 * 60)), fix(base + 120 + (31 * 60))]

    result = partition(early + late)

    expect_dwell_coverage!(result)
    expect(result.visits.size).to eq(1)
    expect(result.visits.first.indexes).to eq((0..4).to_a)
  end

  it 'splits a stay at local midnight' do
    zone = Time.find_zone('Asia/Seoul')
    start = zone.local(2024, 5, 1, 23, 50, 0)
    points = (0..20).map { |minute| fix(start.to_i + (minute * 60)) }

    result = partition(points, timezone: 'Asia/Seoul')

    expect_dwell_coverage!(result)
    expect(result.visits.size).to eq(2)
    expect(result.visits.first.end_ts).to eq(zone.local(2024, 5, 1).end_of_day.to_i)
    expect(result.visits.last.start_ts).to eq(zone.local(2024, 5, 2).beginning_of_day.to_i)
  end

  it 'keeps every point between two confirmed windows on one track' do
    points = (0..20).map { |minute| fix(base + (minute * 60)) }
    locked = [
      { start_ts: base, end_ts: base + 120, place_id: 7 },
      { start_ts: base + 600, end_ts: base + 1_200, place_id: 7 }
    ]

    result = partition(points, locked_visits: locked)

    expect_dwell_coverage!(result)
    middle = points.each_index.select do |index|
      points[index][:timestamp] > base + 120 && points[index][:timestamp] < base + 600
    end
    expect(kinds(result).values_at(*middle)).to all(eq(:track))
    expect(kinds(result)[0..2]).to all(eq(:visit))
  end

  it 'keeps a confirmed window fixed and leaves the edited-out points on the track' do
    points = (0..20).map { |minute| fix(base + (minute * 60)) }
    locked = [{ start_ts: base + 120, end_ts: base + 480, place_id: 7 }]

    result = partition(points, locked_visits: locked)

    expect_dwell_coverage!(result)
    confirmed = result.visits.find { |visit| visit.start_ts == base + 120 && visit.end_ts == base + 480 }
    expect(confirmed).to be_present
    expect(kinds(result)[2, 7]).to all(eq(:visit))
    expect(kinds(result).first).to eq(:track)
    expect(kinds(result).last).to eq(:track)
  end

  it 'uses a place visit radius and the default radius for a place that has none' do
    tight = (0..6).map { |minute| fix(base + (minute * 60), deast: 30) }
    outside_tight = fix(base + 420, deast: 50)
    wide = (0..6).map { |minute| fix(base + (minute * 60), deast: 60) }
    outside_wide = fix(base + 420, deast: 180)

    at_place = partition(tight + [outside_tight], places: [{ id: 1, lat: lat0, lon: lon0, radius: 40 }])
    no_place = partition(wide + [outside_wide], places: [])

    expect_dwell_coverage!(at_place)
    expect_dwell_coverage!(no_place)
    expect(kinds(at_place)[0, 7]).to all(eq(:visit))
    expect(kinds(at_place).last).to eq(:track)
    expect(kinds(no_place)[0, 7]).to all(eq(:visit))
    expect(kinds(no_place).last).to eq(:track)
  end

  it 'reports a stored point that has neither visit nor track' do
    user = create(:user, settings: { 'timezone' => 'Asia/Seoul' })
    day = Time.find_zone('Asia/Seoul').local(2024, 5, 2, 12, 0, 0)
    owned = create(:point, user: user, timestamp: day.to_i, latitude: lat0, longitude: lon0,
                           lonlat: "POINT(#{lon0} #{lat0})")
    track = create(:track, user: user, start_at: day, end_at: day + 1.minute)
    owned.update!(track_id: track.id)
    gap = create(:point, user: user, timestamp: day.to_i + 120, latitude: lat0 + 0.01, longitude: lon0,
                         lonlat: "POINT(#{lon0} #{lat0 + 0.01})", visit_id: nil, track_id: nil)

    expect(described_class::Coverage.gaps(user: user, date: '2024-05-02').pluck(:id)).to eq([gap.id])
    expect(described_class::Coverage.report(user: user, date: '2024-05-02')).to include('unowned=1', "id=#{gap.id}")

    gap.update!(track_id: track.id)
    expect_no_unowned_points!(user: user, date: '2024-05-02')
  end
end
