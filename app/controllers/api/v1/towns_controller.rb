# app/controllers/api/v1/towns_controller.rb
module Api
  module V1
    class TownsController < ApplicationController
      def index
        towns = Town.includes(:merged_into).order(:name)
        towns = towns.where(province_id: params[:province_id]) if params[:province_id]
        towns = towns.search(params[:q]) if params[:q].present?
        render json: towns.map { |t|
          { id: t.id, name: t.name, former_names: t.former_names, display_name: t.display_name,
            merged_into_id: t.merged_into_id, province_id: t.province_id }
        }
      end
    end
  end
end
