# frozen_string_literal: true

require 'rails_helper'

RSpec.describe TransportationModes::CyclingCorrectionReport do
  it 'prints no tracks when the user has none in the range' do
    user = create(:user)
    text = described_class.call(from: Date.new(2026, 11, 26), to: Date.new(2026, 11, 29), user: user)

    expect(text).to eq('no tracks')
  end

  it 'reclassifies a track in the test database for the requested days' do
    user = create(:user)
    user.update!(settings: user.settings.merge('timezone' => 'Asia/Seoul'))
    trip = TransportationTraceGenerator.trip(
      legs: [{ mode: :cycling, duration_s: 600, dt_s: 5 }],
      start_time: Time.find_zone('Asia/Seoul').parse('2026-11-27 09:00:00'),
      seed: 7
    )
    track = create(:track, user: user,
                           start_at: Time.zone.at(trip[:points].first[:timestamp]),
                           end_at: Time.zone.at(trip[:points].last[:timestamp]))
    now = Time.current
    Point.insert_all(trip[:points].map do |row|
      { user_id: user.id, track_id: track.id, timestamp: row[:timestamp],
        lonlat: "SRID=4326;POINT(#{row[:lon]} #{row[:lat]})",
        accuracy: row[:accuracy], velocity: row[:velocity].to_s,
        created_at: now, updated_at: now }
    end)

    text = described_class.call(from: Date.new(2026, 11, 26), to: Date.new(2026, 11, 29), user: user)

    expect(text).to include('2026-11-27')
    expect(track.reload.track_segments).not_to be_empty
  end
end
