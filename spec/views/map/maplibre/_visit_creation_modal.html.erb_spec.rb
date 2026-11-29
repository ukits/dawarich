# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'map/maplibre/_visit_creation_modal', type: :view do
  before do
    without_partial_double_verification do
      allow(view).to receive(:current_user).and_return(create(:user))
    end
  end

  it 'keeps the place picker without a Place heading' do
    render partial: 'map/maplibre/visit_creation_modal'
    doc = Nokogiri::HTML(rendered)
    expect(doc.at_css('[data-visit-creation-v2-target="placeSearch"]')).to be_present
    expect(doc.at_css('label[for="visit-place-picker"]')).to be_nil
    expect(rendered).not_to include('Attached place')
  end
end
