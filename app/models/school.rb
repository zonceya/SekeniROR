# app/models/school.rb
class School < ApplicationRecord
  belongs_to :province
  belongs_to :location
  has_many :user_schools
  has_many :users, through: :user_schools

  # Scopes for filtering
  scope :by_province, ->(province_id) {
    where(province_id: province_id)
  }

  # Matches school name, current town name, or former town name (e.g. "East London" -> KuGompo City)
  scope :search, ->(query) {
    t = "%#{sanitize_sql_like(query.to_s.strip)}%"
    left_joins(location: :town)
      .where("schools.name ILIKE :t OR towns.name ILIKE :t OR towns.former_names ILIKE :t", t: t)
  }

  # Schools in a town; picking an old town (e.g. Nelspruit) returns the new town's schools
  scope :in_town, ->(town_id) {
    joins(:location).where(locations: { town_id: Town.resolve_id(town_id) })
  }

  scope :nearby_for_user, ->(user) {
    return none unless user&.location_id

    user_location = Location.find(user.location_id)
    where(province_id: user_location.town.province_id)
  }

  def full_address
    return "Unknown location" unless location&.town
    "#{location.town.name}, #{location.province}, #{location.country}"
  end

  def town
    location&.town
  end
end

