# frozen_string_literal: true

class Api::V1::TracksController < ApiController
  include SafeTimestampParser

  before_action :authenticate_active_api_user!, only: :rebuild_day
  before_action :require_write_api!, only: :rebuild_day

  def index
    tracks_query = Tracks::IndexQuery.new(user: current_api_user, params: params)
    paginated_tracks = tracks_query.call

    geojson = Tracks::GeojsonSerializer.new(paginated_tracks).call
    geojson = map_read_masker.mask_track_features(geojson)

    tracks_query.pagination_headers(paginated_tracks).each do |header, value|
      response.set_header(header, value)
    end

    render json: geojson
  end

  def show
    track = current_api_user.tracks.includes(:track_segments).find(params[:id])
    geojson = Tracks::GeojsonSerializer.new(track, include_segments: true).call
    return render json: masked_track(geojson) unless clip?(track)

    summary = Tracks::PointGeometryQuery.new(
      points_scope: current_api_user.scoped_points.without_raw_data.not_anomaly,
      import_id: params[:import_id].presence, start_at: clip_range&.first, end_at: clip_range&.last
    ).summary_for(track_id: track.id)
    return head :not_found if summary.nil? && params[:import_id].present?

    apply_summary(geojson[:features].first, summary) if summary
    render json: masked_track(geojson)
  end

  # F34: rebuild tracks for one calendar day in the user's timezone.
  # Reuses Tracks::RebuildDay (same pipeline as timeline "Regenerate Tracks").
  def rebuild_day
    date = rebuild_day_date
    unless date
      return render json: {
        error: I18n.t('controllers.api.v1.tracks.invalid_date')
      }, status: :bad_request
    end

    job = Tracks::RebuildDay.enqueue(current_api_user, date)

    render json: {
      status: 'accepted',
      date: date.iso8601,
      job_id: job&.job_id,
      message: I18n.t('controllers.api.v1.tracks.rebuild_day_queued')
    }, status: :accepted
  end

  private

  def rebuild_day_date
    raw = params[:date].presence || params.dig(:track, :date)
    return if raw.blank?

    Date.iso8601(raw.to_s)
  rescue ArgumentError, TypeError
    nil
  end

  def masked_track(geojson)
    map_read_masker.mask_track_features(geojson)
  end

  def clip?(track)
    return true if params[:import_id].present?
    return false unless clip_range

    track.start_at.to_i < clip_range.first || track.end_at.to_i > clip_range.last
  end

  def clip_range
    return if params[:start_at].blank? || params[:end_at].blank?

    @clip_range ||= [safe_timestamp(params[:start_at]), safe_timestamp(params[:end_at])]
  end

  def apply_summary(feature, summary)
    duration = summary[:end_timestamp] - summary[:start_timestamp]
    feature[:geometry] = summary[:geometry]
    feature[:properties].merge!(
      start_at: Time.zone.at(summary[:start_timestamp]).iso8601,
      end_at: Time.zone.at(summary[:end_timestamp]).iso8601,
      duration:, distance: summary[:distance].round,
      avg_speed: duration.positive? ? (summary[:distance] * 3.6 / duration) : 0.0,
      segments: [], mode_timeline: []
    )
  end
end
