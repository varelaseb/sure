class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  include Assistant::ChangeLog::Tracked
end
