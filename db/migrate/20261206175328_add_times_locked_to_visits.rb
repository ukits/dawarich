# frozen_string_literal: true

class AddTimesLockedToVisits < ActiveRecord::Migration[8.0]
  def change
    add_column :visits, :times_locked, :boolean, default: false, null: false
  end
end
