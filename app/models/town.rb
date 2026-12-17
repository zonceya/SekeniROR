# app/models/town.rb
class Town < ApplicationRecord
  belongs_to :province
  belongs_to :merged_into, class_name: "Town", optional: true   # old town -> new official town
  has_many :merged_towns, class_name: "Town", foreign_key: :merged_into_id
  has_many :locations
  has_many :schools, through: :locations

  scope :search, ->(query) {
    t = "%#{sanitize_sql_like(query.to_s.strip)}%"
    where("towns.name ILIKE :t OR towns.former_names ILIKE :t", t: t)
  }

  # The town whose schools should be used (follows a merge)
  def effective_id
    merged_into_id || id
  end

  def self.resolve_id(id)
    find_by(id: id)&.effective_id || id
  end

  # "Nelspruit (now Mbombela)" / "KuGompo City (East London)" / "Pretoria"
  def display_name
    return "#{name} (now #{merged_into.name})" if merged_into
    former_names.present? ? "#{name} (#{former_names})" : name
  end

  def school_count
    Town.find(effective_id).schools.count
  end
end
