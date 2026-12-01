# frozen_string_literal: true

require 'rails_helper'

RSpec.describe TransportationModes::CyclingCorrection do
  # Straight east trace. Speed is haversine over the same easting the helper
  # uses, so a requested km/h comes back as that speed within a fraction.
  LAT = 37.5665
  LON = 126.9780

  def settings(**overrides)
    described_class::Settings.new({
      enabled: true,
      max_segment_speed_kmh: 30,
      context_max_speed_kmh: 35,
      context_distance_m: 2000,
      break_stop_s: 300
    }.merge(overrides))
  end

  def move_east(lat, lon, meters)
    delta = meters / (111_320.0 * Math.cos(lat * Math::PI / 180.0))
    [lat, lon + delta]
  end

  def trace(start_ts, legs)
    lat = LAT
    lon = LON
    ts = start_ts
    accuracy = legs.first&.fetch(:accuracy, 5.0)
    rows = [point(1, ts, lat, lon, accuracy)]
    legs.each do |leg|
      dt = leg.fetch(:dt, 10)
      step_m = leg[:kmh].to_f * 1000.0 / 3600.0 * dt
      (leg[:seconds] / dt).times do
        lat, lon = move_east(lat, lon, step_m)
        ts += dt
        rows << point(rows.size + 1, ts, lat, lon, leg.fetch(:accuracy, accuracy), leg[:visit_id])
      end
    end
    rows
  end

  def point(id, ts, lat, lon, accuracy, visit_id = nil)
    { point_id: id, ts: ts, lat: lat, lon: lon, accuracy: accuracy, visit_id: visit_id }
  end

  def segment(mode, start_ts, end_ts, source: 'inferred', distance: 1_000)
    {
      mode: mode, source: source,
      start_at: Time.zone.at(start_ts), end_at: Time.zone.at(end_ts),
      distance: distance, duration: end_ts - start_ts,
      avg_speed: 15.0, max_speed: 15.0,
      confidence: :high, confidence_score: 0.9, path_wkt: nil
    }
  end

  def correct(segments, rows, preserved: [], visits: [], **setting_overrides)
    described_class.call(
      segments: segments, rows: rows, preserved: preserved, visits: visits,
      settings: settings(**setting_overrides)
    )
  end

  it 'keeps inferred cycling that is away from driving and under both speed limits' do
    start = Time.zone.parse('2026-11-26 00:00:00').to_i
    rows = trace(start, [{ kmh: 15, seconds: 180 }])
    result = correct([segment(:cycling, start, start + 180)], rows)

    expect(result.changes).to be_empty
    expect(result.segments.map { |item| item[:mode] }).to eq([:cycling])
  end

  it 'turns cycling that touches driving into driving and merges it with that neighbor' do
    start = Time.zone.parse('2026-11-27 00:00:00').to_i
    rows = trace(start, [{ kmh: 15, seconds: 240 }])
    cycling = segment(:cycling, start, start + 120, distance: 400)
    driving = segment(:driving, start + 120, start + 240, distance: 600)
    result = correct([cycling, driving], rows)

    expect(result.changes.map(&:condition)).to eq([1])
    expect(result.segments.size).to eq(1)
    expect(result.segments.first[:mode]).to eq(:driving)
    expect(result.segments.first[:distance]).to eq(1_000)
    expect(result.segments.first[:start_at].to_i).to eq(start)
    expect(result.segments.first[:end_at].to_i).to eq(start + 240)
  end

  it 'turns cycling at or above the segment speed limit into driving' do
    start = Time.zone.parse('2026-11-28 00:00:00').to_i
    rows = trace(start, [{ kmh: 40, seconds: 120 }])
    result = correct([segment(:cycling, start, start + 120)], rows)

    expect(result.changes.map(&:condition)).to eq([2])
    expect(result.changes.first.max_speed_kmh).to be >= 30
    expect(result.segments.map { |item| item[:mode] }).to eq([:driving])
  end

  it 'keeps the same fast segment when the segment speed limit is raised' do
    start = Time.zone.parse('2026-11-28 00:00:00').to_i
    rows = trace(start, [{ kmh: 40, seconds: 120 }])
    result = correct([segment(:cycling, start, start + 120)], rows, max_segment_speed_kmh: 80)

    expect(result.changes).to be_empty
    expect(result.segments.map { |item| item[:mode] }).to eq([:cycling])
  end

  it 'turns cycling into driving when nearby speed reaches the context limit' do
    start = Time.zone.parse('2026-11-29 00:00:00').to_i
    rows = trace(start, [{ kmh: 50, seconds: 60 }, { kmh: 15, seconds: 120 }])
    result = correct([segment(:cycling, start + 60, start + 180)], rows)

    expect(result.changes.map(&:condition)).to eq([3])
    expect(result.segments.map { |item| item[:mode] }).to eq([:driving])
  end

  it 'keeps cycling when the context speed limit is above the nearby speed' do
    start = Time.zone.parse('2026-11-29 00:00:00').to_i
    rows = trace(start, [{ kmh: 50, seconds: 60 }, { kmh: 15, seconds: 120 }])
    result = correct([segment(:cycling, start + 60, start + 180)], rows, context_max_speed_kmh: 80)

    expect(result.changes).to be_empty
    expect(result.segments.map { |item| item[:mode] }).to eq([:cycling])
  end

  it 'ignores fast points beyond the context distance' do
    start = Time.zone.parse('2026-11-26 02:00:00').to_i
    # 10 km/h for 800 s is about 2.2 km, so a 2 km window never reaches the 50 km/h leg.
    rows = trace(start, [{ kmh: 50, seconds: 60 }, { kmh: 10, seconds: 800 }, { kmh: 15, seconds: 120 }])
    segment_start = start + 60 + 800
    result = correct([segment(:cycling, segment_start, segment_start + 120)], rows)

    expect(result.changes).to be_empty

    wide = correct(
      [segment(:cycling, segment_start, segment_start + 120)], rows, context_distance_m: 10_000
    )
    expect(wide.changes.map(&:condition)).to eq([3])
  end

  it 'stops the context window at a visit and at a stop of the configured length' do
    start = Time.zone.parse('2026-11-26 03:00:00').to_i
    rows = trace(start, [{ kmh: 50, seconds: 60 }, { kmh: 0, seconds: 60 }, { kmh: 15, seconds: 120 }])
    cycling = segment(:cycling, start + 120, start + 240)
    visit = { start_ts: start + 61, end_ts: start + 119 }
    expect(correct([cycling], rows, visits: [visit]).changes).to be_empty

    gapped = trace(start, [{ kmh: 50, seconds: 60 }, { kmh: 0, seconds: 300 }, { kmh: 15, seconds: 120 }])
    after_stop = segment(:cycling, start + 360, start + 480)
    expect(correct([after_stop], gapped).changes).to be_empty

    short_stop = correct([after_stop], gapped, break_stop_s: 3600)
    expect(short_stop.changes.map(&:condition)).to eq([3])
  end

  it 'leaves speed samples with accuracy of 30 m, 0, or missing out of the max' do
    start = Time.zone.parse('2026-11-26 04:00:00').to_i
    fast = [segment(:cycling, start, start + 120)]

    [30, 0, nil].each do |accuracy|
      rows = trace(start, [{ kmh: 40, seconds: 120, accuracy: accuracy }])
      expect(correct(fast, rows).changes).to be_empty
    end

    counted = trace(start, [{ kmh: 40, seconds: 120, accuracy: 29 }])
    expect(correct(fast, counted).changes.map(&:condition)).to eq([2])
  end

  it 'changes inferred cycling only' do
    start = Time.zone.parse('2026-11-26 05:00:00').to_i
    rows = trace(start, [{ kmh: 40, seconds: 360 }])
    inferred = segment(:cycling, start, start + 120)
    hinted = segment(:cycling, start + 120, start + 240, source: 'hints+inferred')
    walking = segment(:walking, start + 240, start + 360)
    preserved = TrackSegment.new(
      transportation_mode: :cycling, corrected_at: Time.current,
      start_at: Time.zone.at(start + 400), end_at: Time.zone.at(start + 500)
    )

    result = correct([inferred, hinted, walking], rows, preserved: [preserved])

    expect(result.changes.size).to eq(1)
    expect(result.changes.first.start_at.to_i).to eq(start)
    expect(result.segments.map { |item| [item[:mode], item[:source]] }).to eq(
      [[:driving, 'inferred'], [:cycling, 'hints+inferred'], [:walking, 'inferred']]
    )
    expect(preserved.transportation_mode).to eq('cycling')
  end

  it 'does nothing when correction is disabled' do
    start = Time.zone.parse('2026-11-28 00:00:00').to_i
    rows = trace(start, [{ kmh: 40, seconds: 120 }])
    result = correct([segment(:cycling, start, start + 120)], rows, enabled: false)

    expect(result.changes).to be_empty
    expect(result.segments.map { |item| item[:mode] }).to eq([:cycling])
  end

  # Reproduction of the 2026-11-26..29 check without a live database.
  # 11-27, 11-28, and 11-29 each have one inferred cycling segment that fails
  # a different condition, so cycling on those days is 0 after correction.
  # 11-26 is slow cycling with no driving beside it and stays cycling.
  describe '2026-11-26..29 reproduction' do
    let(:zone) { ActiveSupport::TimeZone['Asia/Seoul'] }

    def day_result(date, legs, segments, **setting_overrides)
      start = zone.parse("#{date} 09:00:00").to_i
      rows = trace(start, legs)
      built = segments.map { |item| segment(item[:mode], start + item[:from], start + item[:to]) }
      result = correct(built, rows, **setting_overrides)
      {
        timezone: zone,
        before: built,
        after: result.segments,
        preserved: [],
        changes: result.changes
      }
    end

    it 'leaves no cycling on 27, 28, or 29 and reports the failing condition' do
      results = [
        day_result('2026-11-26', [{ kmh: 15, seconds: 180 }], [{ mode: :cycling, from: 0, to: 180 }]),
        day_result(
          '2026-11-27', [{ kmh: 15, seconds: 240 }],
          [{ mode: :cycling, from: 0, to: 120 }, { mode: :driving, from: 120, to: 240 }]
        ),
        day_result('2026-11-28', [{ kmh: 40, seconds: 120 }], [{ mode: :cycling, from: 0, to: 120 }]),
        day_result(
          '2026-11-29', [{ kmh: 50, seconds: 60 }, { kmh: 15, seconds: 120 }],
          [{ mode: :cycling, from: 60, to: 180 }]
        )
      ]
      days = TransportationModes::CyclingCorrectionReport.aggregate(
        results, from: Date.new(2026, 11, 26), to: Date.new(2026, 11, 29)
      )
      text = TransportationModes::CyclingCorrectionReport.format(days)

      cycling = days.to_h { |day| [day[:date].iso8601, day[:after].dig('cycling', :count).to_i] }
      expect(cycling).to include('2026-11-26' => 1, '2026-11-27' => 0, '2026-11-28' => 0, '2026-11-29' => 0)
      expect(days.map { |day| day[:changes].map(&:condition) }).to eq([[], [1], [2], [3]])
      expect(text).to include('condition 1', 'condition 2', 'condition 3')
      expect(text).to include('cycling 0 /')
    end

    it 'keeps 28 November cycling when the segment limit is above the trace' do
      kept = day_result(
        '2026-11-28', [{ kmh: 40, seconds: 120 }],
        [{ mode: :cycling, from: 0, to: 120 }], max_segment_speed_kmh: 80
      )
      days = TransportationModes::CyclingCorrectionReport.aggregate(
        [kept], from: Date.new(2026, 11, 28), to: Date.new(2026, 11, 28)
      )

      expect(days.first[:after].dig('cycling', :count)).to eq(1)
    end
  end
end
