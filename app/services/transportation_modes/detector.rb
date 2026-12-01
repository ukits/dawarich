# frozen_string_literal: true

module TransportationModes
  # Orchestrates the detection pipeline for one track:
  # FeatureExtractor (SQL) -> Preprocessor -> Windower -> Decoder -> SegmentAssembler.
  # With fallback (default), failures degrade to a single unknown segment;
  # with fallback: false, errors propagate so callers that replace existing
  # segments can roll back instead of committing a destructive overwrite.
  #
  # Usage:
  #   TransportationModes::Detector.new(track, enabled_modes: [...], preserved: [...]).call
  #   # => array of segment hashes for TrackSegments::BulkInserter
  class Detector
    attr_reader :correction_explanation

    def initialize(track, enabled_modes: nil, preserved: [], fallback: true)
      @track = track
      @enabled_modes = (enabled_modes.presence || Track::TRANSPORTATION_MODES.keys).map(&:to_sym)
      @preserved = preserved
      @fallback = fallback
    end

    def call
      rows = Preprocessor.call(FeatureExtractor.call(@track.id))
      return remember_unchanged(default_unknown_segment) if degenerate?(rows)

      windows = Windower.call(rows)
      return remember_unchanged(default_unknown_segment) if windows.empty?

      decoded = Decoder.call(windows, enabled: @enabled_modes)
      preserved = anchored_preserved
      assembled = SegmentAssembler.call(rows: rows, windows: windows, decoded: decoded,
                                        preserved: preserved)
      apply_cycling_correction(rows, assembled, preserved)
    rescue StandardError => e
      ExceptionReporter.call(e, "Transportation mode detection failed for track #{@track.id}")
      raise unless @fallback

      remember_unchanged(default_unknown_segment)
    end

    private

    # Legacy corrections may still be index-anchored (async backfill hasn't
    # reached their track). The assembler can only clip around time ranges,
    # so resolve them now — otherwise auto segments would overlap the
    # correction. Rows that cannot anchor (points gone) stay skipped.
    def anchored_preserved
      unanchored_ids = @preserved.select { |s| s.start_at.nil? && s.start_index.present? }.map(&:id)
      return @preserved if unanchored_ids.empty?

      TrackSegments::TimeAnchorBackfillJob.anchor_now(unanchored_ids)
      TrackSegment.where(id: @preserved.map(&:id)).to_a
    end

    def apply_cycling_correction(rows, segments, preserved)
      result = CyclingCorrection.call(
        segments: segments, rows: rows, preserved: preserved,
        visits: track_visits, settings: correction_settings
      )
      @correction_explanation = { before: segments, after: result.segments, changes: result.changes }
      result.segments
    end

    def remember_unchanged(segments)
      @correction_explanation = { before: segments, after: segments, changes: [] }
      segments
    end

    def correction_settings
      CyclingCorrection.settings_for(user: @track.user, enabled_modes: @enabled_modes)
    end

    def track_visits
      return [] unless @track.user_id

      Visit.active.where(user_id: @track.user_id)
           .where('visits.started_at < ? AND visits.ended_at > ?', @track.end_at, @track.start_at)
    end

    def degenerate?(rows)
      return true if rows.size < 2

      (rows.last[:ts] - rows.first[:ts]) < Emissions::TUNING[:min_track_duration_s]
    end

    def default_unknown_segment
      [
        {
          mode: :unknown,
          start_at: @track.start_at, end_at: @track.end_at,
          path_wkt: nil,
          distance: @track.distance&.to_i, duration: @track.duration,
          avg_speed: @track.avg_speed&.to_f, max_speed: nil,
          confidence: :low, confidence_score: 0.0,
          source: 'default'
        }
      ]
    end
  end
end
