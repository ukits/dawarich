# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Locations::DwellBoundary::JumpMover do
  let(:lat0) { 37.5 }
  let(:lon0) { 127.0 }
  let(:base) { 1_700_000_000 }
  let(:user) { create(:user) }
  let(:place) { create(:place, user: user, latitude: lat0, longitude: lon0, visit_radius: 100) }
  let(:started) { Time.zone.at(base) }
  let!(:visit) do
    create(:visit, user: user, place: place, status: :confirmed, name: 'Home',
                   started_at: started, ended_at: started + 10.minutes, duration: 10.minutes)
  end

  def east(meters) = meters / (111_320.0 * Math.cos(lat0 * Math::PI / 180))

  def point_at(timestamp, deast:, accuracy:, raw_data:)
    longitude = lon0 + east(deast)
    create(:point, user: user, visit: visit, timestamp: timestamp, accuracy: accuracy,
                   latitude: lat0, longitude: longitude, lonlat: "POINT(#{longitude} #{lat0})",
                   raw_data: raw_data)
  end

  it 'moves a spike onto the visit centre and keeps the stored original coordinates' do
    3.times do |offset|
      point_at(base + (offset * 60), deast: 0, accuracy: 5,
               raw_data: { 'geometry' => { 'type' => 'Point', 'coordinates' => [lon0, lat0] } })
    end
    spike_lon = lon0 + east(80)
    spike = point_at(base + 180, deast: 80, accuracy: 50,
                     raw_data: { 'geometry' => { 'type' => 'Point', 'coordinates' => [spike_lon, lat0] } })

    described_class.apply!(visit)
    spike.reload

    expect(spike.lat).to be_within(1e-5).of(lat0)
    expect(spike.lon).to be_within(1e-5).of(lon0)
    stored = spike.raw_data.dig('geometry', 'coordinates')
    expect(stored[0].to_f).to be_within(1e-8).of(spike_lon)
    expect(stored[1].to_f).to be_within(1e-8).of(lat0)

    visit.soft_delete!
    spike.reload

    expect(spike.lon).to be_within(1e-5).of(spike_lon)
    expect(spike.lat).to be_within(1e-5).of(lat0)
    expect(spike.visit_id).to be_nil
  end

  it 'adds raw_data.geometry.coordinates when the point has no original position' do
    3.times do |offset|
      point_at(base + (offset * 60), deast: 0, accuracy: 5, raw_data: {})
    end
    spike = point_at(base + 180, deast: 80, accuracy: 80, raw_data: {})
    original_lon = spike.lon
    original_lat = spike.lat

    result = described_class.apply!(visit)
    spike.reload

    expect(result[:added_key]).to include(spike.id)
    stored = spike.raw_data.dig('geometry', 'coordinates')
    expect(stored[0].to_f).to be_within(1e-8).of(original_lon)
    expect(stored[1].to_f).to be_within(1e-8).of(original_lat)
    expect(spike.lon).to be_within(1e-5).of(lon0)
    expect(described_class::ORIGINAL_KEY).to eq('raw_data.geometry.coordinates')
  end

  it 'does not move an accurate fix or a mild offset' do
    3.times do |offset|
      point_at(base + (offset * 60), deast: 0, accuracy: 5, raw_data: {})
    end
    accurate = point_at(base + 180, deast: 80, accuracy: 10,
                        raw_data: { 'geometry' => { 'coordinates' => [lon0 + east(80), lat0] } })
    near = point_at(base + 240, deast: 20, accuracy: 40,
                    raw_data: { 'geometry' => { 'coordinates' => [lon0 + east(20), lat0] } })
    accurate_lon = accurate.lon
    near_lon = near.lon

    described_class.apply!(visit)

    expect(accurate.reload.lon).to eq(accurate_lon)
    expect(near.reload.lon).to eq(near_lon)
  end
end
