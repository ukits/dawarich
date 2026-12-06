# frozen_string_literal: true

class Visit < ApplicationRecord
  DEFAULT_NAME = 'Unknown Location'
  USER_TIME_KEYS = %w[started_at ended_at].freeze

  include Demoable
  include Notable

  belongs_to :area, optional: true
  belongs_to :place, optional: true
  belongs_to :user
  has_many :points, dependent: :nullify
  has_many :place_visits, dependent: :destroy
  has_many :suggested_places, through: :place_visits, source: :place

  after_commit :cleanup_old_place_if_orphan, on: :update
  after_commit :propagate_adoption_to_dependents, on: %i[create update]
  # Soft deletion never fires destroy callbacks, so tombstoning must trigger
  # the same orphan-place check or auto-created photon places leak forever;
  # declining hides the visit the same way, so it re-evaluates the place too.
  # One combined callback: registering the same method for separate
  # after_*_commit hooks would silently keep only the last registration.
  after_commit :cleanup_place_if_orphan, on: %i[update destroy], if: :left_active_state?
  after_commit :bust_timeline_month_summary_cache, unless: -> { demo? && previously_new_record? }
  before_destroy :restore_jumped_points
  after_commit :sync_tracks_after_visit_change, on: %i[create update]
  before_validation :recalculate_duration, if: :times_changed_for_duration?

  validates :started_at, :ended_at, :duration, :status, presence: true

  validates :ended_at, comparison: { greater_than: :started_at }
  validates :confidence, numericality: { only_integer: true, in: 0..100 }, allow_nil: true

  enum :status, { suggested: 0, confirmed: 1, declined: 2 }

  # Visible visits. Soft-deleted rows and legacy declines are tombstones:
  # hidden everywhere, but treated as fixed anchors by
  # Visits::Detection::Persister so the detector never resurrects a visit
  # the user removed.
  scope :active, -> { where(deleted_at: nil).where.not(status: :declined) }
  # Visits with time inside from..to. One that ends exactly at `from` belongs
  # to the time before it, as in Timeline::TrackDayShares.
  scope :overlapping, lambda { |from, to|
    where('visits.started_at <= :to AND (visits.ended_at > :from OR visits.started_at >= :from)', from:, to:)
  }
  # Rows the detector may regenerate wholesale. Everything else — confirmed,
  # declined, tombstoned, imported, demo-seeded, times-locked, or annotated
  # with a note — is user-owned and anchors re-detection.
  scope :machine_detected, lambda {
    active.where(status: :suggested, import_id: nil, demo: false, times_locked: false)
          .where.not(id: Note.where(attachable_type: 'Visit').select(:attachable_id))
  }

  POINT_WEIGHT_SQL = '1.0 / GREATEST(COALESCE(points.accuracy, ' \
                     "#{Visits::Detection::StayAssembler::DEFAULT_ACCURACY_M}), 1)".freeze
  CENTER_LATITUDE_SQL = "SUM(ST_Y(points.lonlat::geometry) * #{POINT_WEIGHT_SQL}) / SUM(#{POINT_WEIGHT_SQL})".freeze
  CENTER_LONGITUDE_SQL = "SUM(ST_X(points.lonlat::geometry) * #{POINT_WEIGHT_SQL}) / SUM(#{POINT_WEIGHT_SQL})".freeze

  def self.weighted_centers(visit_ids)
    Point.where(visit_id: visit_ids)
         .group(:visit_id)
         .pluck(:visit_id, Arel.sql(CENTER_LATITUDE_SQL), Arel.sql(CENTER_LONGITUDE_SQL))
         .to_h { |visit_id, latitude, longitude| [visit_id, [latitude.to_f, longitude.to_f]] }
  end

  def soft_delete!
    update!(deleted_at: Time.current)
  end

  def soft_deleted?
    deleted_at.present?
  end

  # True when the payload changes something other than the visit clock.
  # The timeline Save form always posts name alongside times, so a no-op
  # name echo must not count as a confirming edit (F30).
  def should_auto_confirm_from?(attributes)
    return false unless suggested?

    attrs = attributes.stringify_keys
    return false if attrs['status'].present?

    if attrs.key?('place_id') && attrs['place_id'].present? && attrs['place_id'].to_s != place_id.to_s
      return true
    end
    return true if attrs.key?('area_id') && attrs['area_id'].present?

    if attrs.key?('name')
      new_name = attrs['name'].presence
      return true if new_name != name
    end

    false
  end

  # When the user changes started_at/ended_at, lock the clock so detection
  # cannot rewrite it while leaving status alone.
  def apply_user_time_lock(attributes)
    attrs = attributes.stringify_keys
    changing = false

    if attrs.key?('started_at') && attrs['started_at'].present?
      parsed = Time.zone.parse(attrs['started_at'].to_s)
      changing = true if parsed && started_at && parsed.to_i != started_at.to_i
    end

    if attrs.key?('ended_at') && attrs['ended_at'].present?
      parsed = Time.zone.parse(attrs['ended_at'].to_s)
      changing = true if parsed && ended_at && parsed.to_i != ended_at.to_i
    end

    attrs['times_locked'] = true if changing
    attrs
  end

  def self.expected_duration_minutes(started_at, ended_at)
    return nil if started_at.blank? || ended_at.blank?

    ((ended_at - started_at) / 60).to_i
  end

  def confidence_band
    return nil if confidence.nil?
    return :high if confidence >= 70
    return :medium if confidence >= 40

    :low
  end

  def coordinates
    points.pluck(Arel.sql('ST_Y(lonlat::geometry)'), Arel.sql('ST_X(lonlat::geometry)'))
          .map { [_1[0].to_f, _1[1].to_f] }
  end

  def default_name
    display_name
  end

  def display_name
    name.presence || place&.name || location_label.presence || area&.name || DEFAULT_NAME
  end

  def clear_echoed_name
    self.name = nil if name.present? && name.in?([place&.name, area&.name, DEFAULT_NAME])
  end

  def self.display_name_sql
    <<~SQL.squish
      COALESCE(
        NULLIF(visits.name, ''),
        NULLIF(places.name, ''),
        NULLIF(visits.location_label, ''),
        NULLIF(areas.name, ''),
        #{connection.quote(DEFAULT_NAME)}
      )
    SQL
  end

  # in meters
  def default_radius
    return area&.radius if area.present?

    radius = points.map do |point|
      Geocoder::Calculations.distance_between(
        center, [point.lat, point.lon], units: user.safe_settings.distance_unit.to_sym
      )
    end.max

    radius && radius >= 15 ? radius : 15
  end

  def center
    if area.present?
      [area.lat, area.lon]
    elsif place.present?
      [place.lat, place.lon]
    else
      center_from_points
    end
  end

  def adopt!
    return unless demo?

    Visit.transaction do
      super
      place&.adopt!
      place&.tags&.demo&.find_each(&:adopt!)
    end
  end

  private

  def times_changed_for_duration?
    return false if started_at.blank? || ended_at.blank?

    will_save_change_to_started_at? || will_save_change_to_ended_at? || duration.blank?
  end

  # Minutes, matching Visits::Create. Detection and merge may still set
  # duration explicitly; this keeps API/web updates consistent.
  def recalculate_duration
    self.duration = self.class.expected_duration_minutes(started_at, ended_at)
  end

  def center_from_points
    return [0, 0] if points.empty?

    lat_sum = points.sum(&:lat)
    lon_sum = points.sum(&:lon)
    count = points.size.to_f

    [lat_sum / count, lon_sum / count]
  end

  def propagate_adoption_to_dependents
    return if demo?
    return unless previously_new_record? || saved_change_to_demo? || saved_change_to_place_id?
    return unless place&.demo?

    place.adopt!
    place.tags.demo.find_each(&:adopt!)
  end

  def cleanup_old_place_if_orphan
    old_id, = previous_changes['place_id']
    return unless old_id

    Places::DeleteIfOrphanJob.perform_later(old_id)
  end

  def cleanup_place_if_orphan
    return if demo?
    return unless place_id

    Places::DeleteIfOrphanJob.perform_later(place_id)
  end

  def left_active_state?
    destroyed? ||
      (saved_change_to_deleted_at? && deleted_at.present?) ||
      (saved_change_to_status? && declined?)
  end

  # A new active visit (suggested or confirmed), or one the user just hid,
  # changes which points may belong to a track. Tombstoning releases the
  # points first: the row stays so detection does not recreate the visit, and
  # tracks between neighboring visits are rebuilt with those points included
  # again. Machine detection inserts skip the rebuild — StationaryStops already
  # split those dwells when tracks were generated (F20).
  def sync_tracks_after_visit_change
    return if demo? || user_id.blank? || started_at.blank?

    if saved_change_to_deleted_at? && deleted_at.present?
      Locations::DwellBoundary::JumpMover.restore!(self)
      points.update_all(visit_id: nil)
      Tracks::RebuildAroundVisit.enqueue(self)
    elsif track_relevant_visit? && track_relevant_change?
      if previously_new_record? && detection_version.present?
        Locations::DwellBoundary::JumpMover.apply!(self)
        return
      end

      if deleted_at.nil? && ended_at.present? &&
         (confirmed? || saved_change_to_started_at? || saved_change_to_ended_at?)
        Visits::ManualBoundary.realign_visit!(self)
        Locations::DwellBoundary::JumpMover.apply!(self)
      end
      Tracks::RebuildAroundVisit.enqueue(self)
    end
  end

  def restore_jumped_points
    Locations::DwellBoundary::JumpMover.restore!(self)
  end

  def track_relevant_visit?
    !soft_deleted? && (suggested? || confirmed?)
  end

  def track_relevant_change?
    previously_new_record? || saved_change_to_deleted_at? || saved_change_to_status? ||
      saved_change_to_started_at? || saved_change_to_ended_at?
  end

  # Keeps the Timeline calendar/filter-count cache fresh when visits are
  # created or changed by ANY path — background import/detection jobs as well
  # as the controller. Without this, MonthSummary (cached 5 min) serves stale
  # status_counts right after a visit is auto-detected, so the FILTER pills
  # read 0 until the user happens to act. Busts both the old and new month so
  # edits that move a visit across a month boundary clear both.
  def bust_timeline_month_summary_cache
    return unless user

    tz = user.safe_settings.timezone.presence || 'UTC'
    spans = [[started_at, ended_at], [started_at_before_last_save, ended_at_before_last_save]]

    spans.select(&:first).flat_map { |from, to| Timeline::MonthSummary.months_spanning(from, to, tz) }
         .uniq.each { |month_start| Rails.cache.delete(Timeline::MonthSummary.cache_key_for(user, month_start)) }
  rescue StandardError => e
    Rails.logger.warn("[Visit##{id}] timeline month cache bust failed: #{e.class}: #{e.message}")
  end
end
