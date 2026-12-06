# frozen_string_literal: true

FactoryBot.define do
  factory :visit do
    user
    started_at { Time.zone.now }
    ended_at { started_at + 1.hour }
    duration { 60 }
    times_locked { false }
    name { 'Visit' }
    status { 'suggested' }
  end
end
