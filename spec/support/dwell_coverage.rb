# frozen_string_literal: true

RSpec.configure do |config|
  config.include(Module.new do
    def expect_dwell_coverage!(partition)
      expect(partition.unowned).to eq([])
      expect(partition.assignments).to all(be_in(%i[visit track]))
    end

    def expect_no_unowned_points!(user:, date:)
      gaps = Locations::DwellBoundary::Coverage.gaps(user: user, date: date)
      expect(gaps.count).to eq(0), Locations::DwellBoundary::Coverage.report(user: user, date: date)
    end
  end)
end
