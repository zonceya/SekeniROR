# app/controllers/api/v1/web_shop_controller.rb
#
# Public, read-only endpoints for the SkoolSwap WEBSITE only.
# The Android app does not use this controller, so changes here cannot affect it.
module Api
  module V1
    class WebShopController < ApplicationController
      protect_from_forgery with: :null_session
      skip_before_action :verify_authenticity_token, raise: false

      # GET /api/v1/schools/:id/web_items
      def web_items
        school = School.find_by(id: params[:id])
        return render json: { error: "School not found" }, status: :not_found unless school

        items = Item.where(school_id: school.id, deleted: false, status: [:active, :sold])
                    .includes(:brand, :main_category, images_attachments: :blob)
                    .order(Arel.sql("CASE WHEN items.status = #{Item.statuses[:active]} THEN 0 ELSE 1 END"), created_at: :desc)
                    .limit(200)

        render json: {
          school_id: school.id,
          items: items.map { |item| web_item_json(item) }
        }, status: :ok
      rescue => e
        Rails.logger.error "web_items error for school #{params[:id]}: #{e.message}"
        render json: { error: "Could not load items" }, status: :internal_server_error
      end

      private

      # Only what the website shows; no seller, shop or inventory details.
      def web_item_json(item)
        {
          id:            item.id,
          name:          item.name,
          price:         item.price,
          status:        item.status,              # "active" or "sold"
          brand:         item.brand&.name,
          color:         item.meta_color.presence,
          size:          item.meta_size.presence,
          main_category: item.main_category&.name,
          cover_photo:   item.cover_photo
        }
      end
    end
  end
end