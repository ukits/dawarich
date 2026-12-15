# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'POST /api/v1/tracks/rebuild_day', type: :request do
  include ActiveJob::TestHelper

  let(:zone) { ActiveSupport::TimeZone['Asia/Seoul'] }
  let(:user) { create(:user) }
  let(:day) { Date.new(2024, 10, 3) }
  let(:headers) { { 'Authorization' => "Bearer #{user.api_key}" } }

  before do
    user.update!(settings: user.settings.merge('timezone' => 'Asia/Seoul'))
    clear_enqueued_jobs
  end

  def bounds_for(date)
    Time.use_zone('Asia/Seoul') do
      local_day = date.in_time_zone
      [local_day.beginning_of_day, local_day.end_of_day]
    end
  end

  it 'enqueues Tracks::ParallelGeneratorJob for the user local day and returns 202' do
    start_at, end_at = bounds_for(day)

    expect do
      post '/api/v1/tracks/rebuild_day', params: { date: day.iso8601 }, headers: headers
    end.to have_enqueued_job(Tracks::ParallelGeneratorJob).with(
      user.id,
      hash_including(mode: :bulk, start_at: start_at, end_at: end_at)
    )

    expect(response).to have_http_status(:accepted)
    json = response.parsed_body
    expect(json['status']).to eq('accepted')
    expect(json['date']).to eq(day.iso8601)
    expect(json['job_id']).to be_present
    expect(json['message']).to be_present
  end

  it 'accepts date from the JSON body' do
    expect do
      post '/api/v1/tracks/rebuild_day',
           params: { date: day.iso8601 },
           headers: headers.merge('CONTENT_TYPE' => 'application/json'),
           as: :json
    end.to have_enqueued_job(Tracks::ParallelGeneratorJob)

    expect(response).to have_http_status(:accepted)
  end

  it 'returns 400 for an invalid date' do
    expect do
      post '/api/v1/tracks/rebuild_day', params: { date: 'yesterday' }, headers: headers
    end.not_to have_enqueued_job(Tracks::ParallelGeneratorJob)

    expect(response).to have_http_status(:bad_request)
    expect(response.parsed_body['error']).to be_present
  end

  it 'returns 400 when date is missing' do
    post '/api/v1/tracks/rebuild_day', headers: headers

    expect(response).to have_http_status(:bad_request)
  end

  it 'requires authentication' do
    post '/api/v1/tracks/rebuild_day', params: { date: day.iso8601 }

    expect(response).to have_http_status(:unauthorized)
  end
end
