# frozen_string_literal: true

namespace :transportation_modes do
  desc 'Reclassify tracks from FROM through TO (YYYY-MM-DD) and print the cycling-correction diff. ' \
       'Optional USER_ID or USER_EMAIL. Uses the current Rails database; do not point it at production.'
  task cycling_correction: :environment do
    from = Date.parse(ENV.fetch('FROM'))
    to = Date.parse(ENV.fetch('TO'))
    user = if ENV['USER_ID'].present?
             User.find(ENV['USER_ID'])
           elsif ENV['USER_EMAIL'].present?
             User.find_by!(email: ENV['USER_EMAIL'])
           end
    puts TransportationModes::CyclingCorrectionReport.call(from: from, to: to, user: user)
  end
end
