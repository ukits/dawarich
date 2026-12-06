# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Visits::DurationRecalculator do
  let(:user) { create(:user) }
  let(:started) { Time.zone.parse('2026-05-15 10:00:00 UTC') }

  def stale_visit(**attrs)
    visit = create(:visit, user: user, started_at: started, ended_at: started + 1.hour, duration: 60, **attrs)
    visit.update_columns(duration: 999, updated_at: Time.current)
    visit
  end

  it 'reports mismatched visits without writing in dry-run' do
    visit = stale_visit

    result = described_class.call(user: user, dry_run: true)

    expect(result[:total]).to eq(1)
    expect(result[:updated]).to eq(0)
    expect(visit.reload.duration).to eq(999)
  end

  it 'repairs duration minutes without changing started_at or ended_at' do
    visit = stale_visit
    started_at = visit.started_at
    ended_at = visit.ended_at

    result = described_class.call(user: user, dry_run: false)

    expect(result[:updated]).to eq(1)
    expect(visit.reload).to have_attributes(duration: 60, started_at:, ended_at:)
  end

  it 'scopes repairs to the rebuild window used by track generation' do
    in_window = stale_visit
    outside = stale_visit(started_at: started + 2.days, ended_at: started + 2.days + 1.hour)
    outside.update_columns(duration: 42)

    described_class.call(
      user: user,
      start_at: started - 1.hour,
      end_at: started + 2.hours,
      dry_run: false
    )

    expect(in_window.reload.duration).to eq(60)
    expect(outside.reload.duration).to eq(42)
  end
end
