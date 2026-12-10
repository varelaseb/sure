class GiveDebtGoalsLandmarkIcon < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE goals SET icon = 'landmark' WHERE goal_type = 'debt' AND icon IS NULL"
  end

  def down
  end
end
