# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Map timeline regenerate tracks', type: :request do
  include ActiveJob::TestHelper

  let(:zone) { ActiveSupport::TimeZone['Asia/Seoul'] }
  let(:user) { create(:user) }
  let(:day) { Date.new(2026, 3, 15) }
  let(:start_at) { zone.parse('2026-03-15 00:00:00') }
  let(:end_at) { zone.parse('2026-03-15 23:59:59') }

  before do
    user.update!(settings: user.settings.merge('timezone' => 'Asia/Seoul'))
    sign_in user
  end

  def seoul(text)
    zone.parse(text)
  end

  describe 'GET /map/timeline_feeds' do
    it 'places Regenerate Tracks beside Select on the day being viewed' do
      create(:visit, user: user, name: 'Home', started_at: seoul('2026-03-15 08:00'),
                     ended_at: seoul('2026-03-15 09:00'), duration: 3600)
      create(:visit, user: user, name: 'Work', started_at: seoul('2026-03-15 10:00'),
                     ended_at: seoul('2026-03-15 11:00'), duration: 3600)

      get map_timeline_feeds_path(start_at: start_at.iso8601, end_at: end_at.iso8601)

      meta = Nokogiri::HTML(response.body).at_css('.timeline-day-header__meta')
      labels = meta.css('button').map { |button| button.text.strip }

      expect(response).to have_http_status(:success)
      expect(labels).to eq(['Select', 'Regenerate Tracks'])
      expect(meta.at_css('[data-testid="regenerate-tracks"]')['data-turbo-confirm'])
        .to eq("Delete this day's tracks and build them again? Visits stay.")
    end

    it 'shows Regenerate Tracks on an empty day' do
      get map_timeline_feeds_path(start_at: start_at.iso8601, end_at: end_at.iso8601)

      button = Nokogiri::HTML(response.body).at_css('[data-testid="regenerate-tracks"]')

      expect(button.text.strip).to eq('Regenerate Tracks')
      expect(button.ancestors('form').first.at_css('input[name="date"]')['value']).to eq(day.iso8601)
    end
  end

  describe 'POST /map/timeline_feeds/regenerate_tracks' do
    let!(:visit) do
      create(:visit, user: user, name: 'Home', started_at: seoul('2026-03-15 10:00'),
                     ended_at: seoul('2026-03-15 11:00'), duration: 3600)
    end
    let!(:day_track) do
      create(:track, user: user, start_at: seoul('2026-03-15 12:00'), end_at: seoul('2026-03-15 13:00'))
    end
    let!(:spanning_track) do
      create(:track, user: user, start_at: seoul('2026-03-14 23:00'), end_at: seoul('2026-03-15 01:00'))
    end
    let!(:other_day_track) do
      create(:track, user: user, start_at: seoul('2026-03-16 12:00'), end_at: seoul('2026-03-16 13:00'))
    end
    let!(:other_user_track) do
      create(:track, start_at: seoul('2026-03-15 12:00'), end_at: seoul('2026-03-15 13:00'))
    end
    let!(:point) do
      create(:point, user: user, visit: visit, track: day_track, timestamp: seoul('2026-03-15 10:30').to_i)
    end

    before { clear_enqueued_jobs }

    it 'deletes tracks that overlap that local day, keeps visits, and enqueues a rebuild' do
      bounds = Time.use_zone('Asia/Seoul') do
        local_day = day.in_time_zone
        [local_day.beginning_of_day, local_day.end_of_day]
      end

      expect do
        post regenerate_tracks_map_timeline_feeds_path, params: { date: day.iso8601 }, as: :turbo_stream
      end.to have_enqueued_job(Tracks::ParallelGeneratorJob).with(
        user.id,
        hash_including(mode: :bulk, start_at: bounds.first, end_at: bounds.last)
      )

      expect(response).to have_http_status(:success)
      expect(Nokogiri::HTML(response.body).at_css('.flash-message__text').text)
        .to eq("Rebuilding this day's tracks. Visits stay.")

      Tracks::ParallelGenerator.new(
        user, start_at: bounds.first, end_at: bounds.last, mode: :bulk
      ).call

      expect(Track.exists?(day_track.id)).to be(false)
      expect(Track.exists?(spanning_track.id)).to be(false)
      expect(Track.exists?(other_day_track.id)).to be(true)
      expect(Track.exists?(other_user_track.id)).to be(true)
      expect(Visit.exists?(visit.id)).to be(true)
      expect(point.reload.visit_id).to eq(visit.id)
      expect(Tracks::TimeChunkProcessorJob).to have_been_enqueued.with(user.id, anything, anything)
    end

    it 'does not delete tracks when the date is not a day' do
      post regenerate_tracks_map_timeline_feeds_path, params: { date: 'yesterday' }, as: :turbo_stream

      expect(response).to have_http_status(:unprocessable_content)
      expect(Track.where(id: [day_track.id, other_day_track.id, spanning_track.id]).count).to eq(3)
      expect(Visit.exists?(visit.id)).to be(true)
      expect(enqueued_jobs.map { |job| job[:job] }).not_to include(Tracks::ParallelGeneratorJob)
    end
  end
end
