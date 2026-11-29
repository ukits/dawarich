# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Map::TimelineFeeds', type: :request do
  let(:user) { create(:user) }
  let(:day) { Time.zone.parse('2025-01-15 00:00:00') }

  describe 'GET /map/timeline_feeds' do
    context 'when not signed in' do
      it 'redirects to sign in' do
        get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

        expect(response).to have_http_status(:redirect)
      end
    end

    context 'when signed in' do
      before { sign_in user }

      it 'returns http success with empty data' do
        get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

        expect(response).to have_http_status(:success)
        expect(response.body).to include('No visits tracked this day')
      end

      context 'with visits and tracks' do
        let(:place) { create(:place, :with_geodata, name: 'Home', city: 'Berlin', country: 'Germany') }

        let!(:visit) do
          create(:visit,
                 user: user,
                 place: place,
                 name: 'Home',
                 started_at: day + 7.hours,
                 ended_at: day + 8.hours,
                 duration: 3600)
        end

        let!(:track) do
          create(:track,
                 user: user,
                 start_at: day + 8.hours,
                 end_at: day + 8.hours + 30.minutes,
                 distance: 8500,
                 duration: 1800,
                 dominant_mode: :cycling,
                 avg_speed: 17.0,
                 elevation_gain: 120,
                 elevation_loss: 80)
        end

        it 'renders day accordion with entries' do
          get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

          expect(response).to have_http_status(:success)
          expect(response.body).to include('Wednesday, January 15')
          expect(response.body).to include('Home')
          expect(response.body).to include('cycled')
          expect(response.body).to include('8.5 km')
        end

        it 'shows the visit id on the row' do
          create(:tagging, tag: create(:tag, user: user, name: 'cafe'), taggable: place)
          get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

          row = Nokogiri::HTML(response.body).at_css("#visit_entry_#{visit.id}")
          label = row.at_css('.visit-row__place-id').text.strip
          bits = row.css('.visit-row__meta > :not(.visit-row__sep)').map { |node| node.text.strip }

          expect(visit.id).not_to eq(place.id)
          expect(label).to eq("##{visit.id}")
          expect(label).not_to include('Place')
          expect(row.at_css("[data-testid='visit-name-#{visit.id}']")['title']).to eq('')
          expect(bits).to eq(["0 pts", "##{visit.id}", '#cafe'])
          expect(row.css('.visit-row__sep').map(&:text)).to eq([' · ', ' · '])
        end

        it 'includes Stimulus action attributes wired for timeline-feed controller' do
          get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

          # The timeline-feed controller is now mounted on the settings panel wrapper
          # (app/views/map/maplibre/_settings_panel.html.erb). The feed partial renders
          # action attributes that target it.
          expect(response.body).to include('click->timeline-feed#')
        end

        it 'includes turbo-frame for track info' do
          get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

          expect(response.body).to include("track-info-#{track.id}")
        end
      end

      context 'with visits that share a track through their points' do
        let!(:linked_track) { create(:track, user: user) }
        let!(:linked_visit) do
          create(:visit, user: user, name: 'Station', started_at: day + 9.hours, ended_at: day + 10.hours,
                         duration: 60)
        end
        let!(:other_visit) do
          create(:visit, user: user, name: 'Next stop', started_at: day + 11.hours, ended_at: day + 12.hours,
                         duration: 60)
        end
        let!(:plain_visit) do
          create(:visit, user: user, name: 'Nowhere', started_at: day + 14.hours, ended_at: day + 15.hours,
                         duration: 60)
        end

        before do
          create(:point, user: user, visit: linked_visit, track: linked_track)
          create(:point, user: user, visit: other_visit, track: linked_track)
          create(:point, user: user, visit: other_visit, track: linked_track)
        end

        it 'names the shared track and how many visits it has' do
          get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

          page = Nokogiri::HTML(response.body)
          linked = page.at_css("[data-testid='visit-name-#{linked_visit.id}']")
          other = page.at_css("[data-testid='visit-name-#{other_visit.id}']")
          plain = page.at_css("[data-testid='visit-name-#{plain_visit.id}']")

          expect(linked['title']).to eq("Track ID ##{linked_track.id} · 2 visits")
          expect(other['title']).to eq("Track ID ##{linked_track.id} · 2 visits")
          expect(plain['title']).to eq('')
          expect(page.at_css("#visit_entry_#{linked_visit.id} .visit-row__place-id").text.strip)
            .to eq("##{linked_visit.id}")
        end
      end

      context 'with a suggested visit that has no place suggestions' do
        let!(:bare_suggested) do
          create(:visit,
                 user: user,
                 place: nil,
                 name: 'Mystery Stop',
                 status: :suggested,
                 started_at: day + 9.hours,
                 ended_at: day + 10.hours,
                 duration: 3600)
        end

        it 'marks the name and confirms from the editor, between delete and save' do
          get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

          expect(response).to have_http_status(:success)
          row = Nokogiri::HTML(response.body).at_css("#visit_entry_#{bare_suggested.id}")
          expect(row.at_css('.visit-row__title [data-testid="visit-suggested-dot"]')).to be_present
          expect(row.at_css('.visit-row__actions [data-testid="visit-confirm"]')).to be_nil
          foot = row.at_css('.visit-editor__foot')
          expect(foot.css('[data-testid]').map { |node| node['data-testid'] }).to eq(
            %w[visit-delete visit-confirm visit-editor-save]
          )
          expect(row.at_css('.visit-editor__name-form [data-testid="visit-editor-save"]')).to be_nil
          expect(foot.at_css('[data-testid="visit-editor-save"]')['form']).to eq(
            "visit-editor-name-form-#{bare_suggested.id}"
          )
          expect(foot.at_css('[data-testid="visit-confirm"]').text.strip).to eq('Confirm')
          expect(foot.at_css('input[name="visit[status]"]')['value']).to eq('confirmed')
          expect(foot.at_css('[data-testid="visit-confirm"]').parent['action']).to eq(visit_path(bare_suggested))
          expect(row.at_css('.visit-row__place-id').text.strip).to eq("##{bare_suggested.id}")
          bits = row.css('.visit-row__meta > :not(.visit-row__sep)').map { |node| node.text.strip }
          expect(bits).to eq(["0 pts", "##{bare_suggested.id}"])
          expect(row.css('.visit-row__sep').map(&:text)).to eq([' · '])
        end
      end

      context 'with a suggested visit that has a place' do
        let(:suggested_place) { create(:place, name: 'Cafe Central') }
        let!(:placed_suggested) do
          create(:visit,
                 user: user,
                 place: suggested_place,
                 name: 'Cafe Central',
                 status: :suggested,
                 started_at: day + 11.hours,
                 ended_at: day + 12.hours,
                 duration: 3600)
        end

        it 'marks the name and keeps confirm in the editor, with no review card' do
          get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

          expect(response).to have_http_status(:success)
          row = Nokogiri::HTML(response.body).at_css("#visit_entry_#{placed_suggested.id}")
          expect(row.at_css('.visit-row__title [data-testid="visit-suggested-dot"]')).to be_present
          expect(row.at_css('.visit-editor__foot [data-testid="visit-confirm"]')).to be_present
          expect(response.body).not_to include('suggested-picker')
        end

        it 'offers bulk confirm for the selected visits' do
          get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

          bar = Nokogiri::HTML(response.body).at_css('[data-testid="visit-bulk-confirm"]')
          form = bar.ancestors('form').first
          expect(form['action']).to eq(bulk_update_visits_path)
          expect(form.at_css('input[name="status"]')['value']).to eq('confirmed')
        end
      end

      context 'with a confirmed visit' do
        let!(:confirmed_visit) do
          create(:visit,
                 user: user,
                 name: 'Already kept',
                 status: :confirmed,
                 started_at: day + 14.hours,
                 ended_at: day + 15.hours,
                 duration: 3600)
        end

        it 'keeps edit and shows neither the name dot nor confirm' do
          get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

          row = Nokogiri::HTML(response.body).at_css("#visit_entry_#{confirmed_visit.id}")
          expect(row.at_css('[data-testid="visit-edit"]')).to be_present
          expect(row.at_css('[data-testid="visit-suggested-dot"]')).to be_nil
          expect(row.at_css('[data-testid="visit-confirm"]')).to be_nil
        end
      end

      context 'with a track that crosses midnight in the user timezone' do
        let(:user) { create(:user, settings: { 'timezone' => 'Europe/Berlin' }) }
        let(:day_b) { Date.new(2026, 4, 28) }

        before do
          Time.use_zone('Europe/Berlin') do
            create(
              :track,
              user: user,
              start_at: Time.zone.local(2026, 4, 27, 23, 30),
              end_at: Time.zone.local(2026, 4, 28, 2, 0),
              distance: 180_000,
              duration: 9_000,
              dominant_mode: :driving
            )
          end
        end

        it 'renders the continuation card with arrival time and pro-rata distance copy' do
          get map_timeline_feeds_path(
            start_at: day_b.in_time_zone('Europe/Berlin').beginning_of_day.iso8601,
            end_at: day_b.in_time_zone('Europe/Berlin').end_of_day.iso8601
          )

          expect(response).to have_http_status(:success)
          expect(response.body).to include('continued from Apr 27, arrived')
          expect(response.body).to match(/\d+\.\d+ km of 180\.0 km/)
        end
      end
    end
  end

  describe 'GET /map/timeline_feeds/calendar' do
    context 'when not signed in' do
      it 'redirects to sign in' do
        get calendar_map_timeline_feeds_path

        expect(response).to have_http_status(:redirect)
      end
    end

    context 'when signed in' do
      before { sign_in user }

      it 'returns 200 with the calendar turbo-frame' do
        get calendar_map_timeline_feeds_path

        expect(response).to have_http_status(:success)
        expect(response.body).to include('turbo-frame id="timeline-calendar-frame"')
      end

      it 'renders the requested month and includes calendar day cells' do
        get calendar_map_timeline_feeds_path(month: '2026-04')

        expect(response).to have_http_status(:success)
        expect(response.body).to include('data-day="2026-04-22"')
        expect(response.body).to include('data-testid="calendar-day"')
        expect(response.body).to include('data-action="click->timeline-feed#selectDay"')
      end

      it 'applies heat-N class to each cell' do
        get calendar_map_timeline_feeds_path(month: '2026-04')

        expect(response.body).to match(/class="[^"]*heat-0[^"]*"/)
      end

      it 'includes previous/next month navigation' do
        get calendar_map_timeline_feeds_path(month: '2026-04')

        expect(response.body).to include('month=2026-03')
        expect(response.body).to include('month=2026-05')
      end

      it 'marks only days that still have a suggested visit' do
        create(:visit, user: user, status: :suggested,
                       started_at: Time.zone.parse('2026-04-10 09:00'),
                       ended_at: Time.zone.parse('2026-04-10 10:00'),
                       duration: 60)
        create(:visit, user: user, status: :confirmed,
                       started_at: Time.zone.parse('2026-04-11 09:00'),
                       ended_at: Time.zone.parse('2026-04-11 10:00'),
                       duration: 60)

        get calendar_map_timeline_feeds_path(month: '2026-04')

        doc = Nokogiri::HTML(response.body)
        expect(doc.at_css('[data-day="2026-04-10"] .suggestion-dot')).to be_present
        expect(doc.at_css('[data-day="2026-04-11"] .suggestion-dot')).to be_nil
      end
    end
  end

  describe 'GET /map/timeline_feeds/:id/track_info' do
    context 'when not signed in' do
      it 'redirects to sign in' do
        track = create(:track, user: user)
        get track_info_map_timeline_feed_path(track)

        expect(response).to have_http_status(:redirect)
      end
    end

    context 'when signed in' do
      before { sign_in user }

      it 'renders track info for own track' do
        track = create(:track,
                       user: user,
                       distance: 5000,
                       avg_speed: 20.0,
                       elevation_gain: 100,
                       elevation_loss: 50,
                       dominant_mode: :cycling)

        get track_info_map_timeline_feed_path(track)

        expect(response).to have_http_status(:success)
        expect(response.body).to include('5.0 km')
        expect(response.body).to include('20.0 km/h')
        expect(response.body).to include('100 m')
        expect(response.body).to include('Cycling')
      end

      it 'returns 404 for other users track' do
        other_user = create(:user)
        track = create(:track, user: other_user)

        get track_info_map_timeline_feed_path(track)

        expect(response).to have_http_status(:not_found)
      end

      it 'renders a Share button targeting the share-link-modal frame' do
        track = create(:track, user: user)

        get track_info_map_timeline_feed_path(track)

        expect(response.body).to include(new_track_share_link_path(track))
        expect(response.body).to include('share-link-modal')
      end
    end
  end

  describe 'privacy zones' do
    let(:day) { Time.zone.parse('2025-01-15 00:00:00') }

    before do
      sign_in user
      home = create(:place, user:, name: 'Home', latitude: 52.444, longitude: 13.5, lonlat: 'POINT(13.5 52.444)')
      cafe = create(:place, user:, name: 'Cafe', latitude: 52.6, longitude: 13.7, lonlat: 'POINT(13.7 52.6)')
      tag = create(:tag, :privacy_zone, user:, privacy_radius_meters: 500)
      create(:tagging, tag:, taggable: home)
      create(:visit, user:, place: home, area: nil, name: 'Home', started_at: day + 7.hours, ended_at: day + 8.hours)
      create(:visit, user:, place: cafe, area: nil, name: 'Cafe', started_at: day + 10.hours,
                     ended_at: day + 11.hours)
    end

    it 'lists the in-zone visit without putting its coordinates on the page' do
      get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)

      page = Nokogiri::HTML(response.body)
      rows = page.css('[data-testid="visit-row"]').index_by { |row| row['aria-label'].split(' · ').first }
      bounds = JSON.parse(page.at_css('.timeline-day')['data-bounds'])

      expect(rows.keys).to contain_exactly('Home', 'Cafe')
      expect(rows['Home']['data-visit-lat']).to be_nil
      expect(rows['Cafe']['data-visit-lat']).to eq('52.6')
      expect(bounds['sw_lat']).to eq(52.6)
    end
  end

  describe 'local time of the place' do
    let(:user) { create(:user, settings: { 'timezone' => 'Europe/Berlin' }) }
    let(:day) { Time.use_zone('Europe/Berlin') { Time.zone.parse('2025-01-15 00:00:00') } }
    let(:wichita) do
      create(:place, user:, name: 'Wichita', latitude: 37.69, longitude: -97.34, lonlat: 'POINT(-97.34 37.69)')
    end
    let(:berlin) do
      create(:place, user:, name: 'Berlin', latitude: 52.52, longitude: 13.40, lonlat: 'POINT(13.4 52.52)')
    end

    before do
      Timezone.create!(tzid: 'America/Chicago',
                       geom: 'SRID=4326;POLYGON((-100 37, -94.6 37, -94.6 40, -100 40, -100 37))')
      Timezone.create!(tzid: 'Europe/Berlin', geom: 'SRID=4326;POLYGON((6 47, 15 47, 15 55, 6 55, 6 47))')
      sign_in user
    end

    def page_for_day
      get map_timeline_feeds_path(start_at: day.iso8601, end_at: (day + 1.day).iso8601)
      Nokogiri::HTML(response.body)
    end

    it 'adds the time at the place to a visit in another time zone' do
      visit = create(:visit, user:, place: wichita, area: nil, name: 'Wichita',
                             started_at: day + 2.hours, ended_at: day + 3.hours, duration: 60)

      row = page_for_day.at_css("#visit_entry_#{visit.id}")
      expect(row.at_css('.visit-row__start').text.strip).to eq('02:00')
      expect(row.at_css('.visit-row__end').text.strip).to eq('- 03:00')
      expect(row.at_css('.timeline-local-time').text.strip).to eq('Jan 14, 19:00 local')
      expect(row['aria-label']).to include('Jan 14, 19:00 local')
    end

    it 'adds nothing to a visit in the account time zone' do
      visit = create(:visit, user:, place: berlin, area: nil, name: 'Berlin',
                             started_at: day + 9.hours, ended_at: day + 10.hours, duration: 60)

      row = page_for_day.at_css("#visit_entry_#{visit.id}")
      expect(row.at_css('.timeline-local-time')).to be_nil
      expect(row['aria-label']).not_to include('local')
    end

    it 'adds no local time to the rows that continue a visit or journey after midnight' do
      create(:visit, user:, place: wichita, area: nil, name: 'Wichita',
                     started_at: day + 20.hours, ended_at: day + 26.hours, duration: 360)
      create(:track, user:, start_at: day + 23.hours, end_at: day + 25.hours,
                     original_path: 'LINESTRING(-97.34 37.69, -97.2 37.8)')

      get map_timeline_feeds_path(start_at: (day + 1.day).iso8601, end_at: (day + 2.days).iso8601)
      next_day = Nokogiri::HTML(response.body)

      expect(next_day.css('.visit-row, .timeline-entry--journey').size).to eq(2)
      expect(next_day.css('.timeline-local-time')).to be_empty
    end

    it 'adds the time at the start to a journey that starts in another time zone' do
      create(:track, user:, start_at: day + 4.hours, end_at: day + 5.hours,
                     original_path: 'LINESTRING(-97.34 37.69, -97.2 37.8)')

      leg = page_for_day.at_css('.timeline-entry--journey')
      expect(leg.at_css('.journey-leg__time').text.strip).to eq('04:00')
      expect(leg.at_css('.timeline-local-time').text.strip).to eq('Jan 14, 21:00 local')
    end
  end
end
