# app/controllers/api/v1/user_schools_controller.rb
module Api
  module V1
    class UserSchoolsController < ApplicationController
      protect_from_forgery with: :null_session
      skip_before_action :verify_authenticity_token
      before_action :authenticate_user
      before_action :set_user_school, only: [:update, :destroy]

      # GET /api/v1/user_schools/current
      def current
        cache_key = "user_schools_current_#{@current_user.id}"
        cached = Rails.cache.read(cache_key)
        
        if cached
          Rails.logger.info "📚 Serving from CACHE for user #{@current_user.id}"
          return render json: cached, status: :ok
        end
        
        Rails.logger.info "📚 Cache MISS - loading from database for user #{@current_user.id}"
        user_school = @current_user.current_school_mapping
        
        response_data = if user_school
          {
            school_mapped: true,
            school: {
              id: user_school.school_id,
              name: user_school.school.name,
              province_id: user_school.school.province_id,
              location_id: user_school.school.location_id,
              school_type: user_school.school.school_type,
              mapping_id: user_school.id,
              mapped_at: user_school.created_at,
              updated_at: user_school.updated_at
            }
          }
        else
          {
            school_mapped: false,
            school: nil
          }
        end
        
        # Cache for 1 hour
        Rails.cache.write(cache_key, response_data, expires_in: 1.hour)
        
        render json: response_data, status: :ok
      end

      # POST /api/v1/user_schools
      def create
        Rails.logger.info "📚 Creating school mapping for user #{@current_user.id}"

        # Check if user already has a school
        if @current_user.school_mapped?
          existing = @current_user.current_school_mapping
          
          return render json: {
            error: "User already has a school mapped. Use UPDATE to change schools.",
            school_mapped: true,
            school: {
              id: existing.school_id,
              name: existing.school.name,
              mapping_id: existing.id,
              mapped_at: existing.created_at
            }
          }, status: :unprocessable_entity
        end

        # Validate school_id parameter
        unless params[:school_id].present?
          return render json: {
            error: "School ID is required"
          }, status: :bad_request
        end

        # Find the school with eager loading
        school = School.includes(:province).find_by(id: params[:school_id])
        unless school
          Rails.logger.error "❌ School not found with ID: #{params[:school_id]}"
          
          return render json: {
            error: "School not found"
          }, status: :not_found
        end

        # Create the mapping
        user_school = UserSchool.new(
          user_id: @current_user.id,
          school_id: school.id
        )

        if user_school.save
          Rails.logger.info "✅ School mapped successfully for user #{@current_user.id} to #{school.name}"
          
          # Clear cache
          clear_user_cache
          
          render json: {
            success: true,
            message: "School mapped successfully",
            school_mapped: true,
            school: school_response(user_school)
          }, status: :created
        else
          Rails.logger.error "❌ Failed to save school mapping: #{user_school.errors.full_messages}"
          
          render json: {
            error: "Failed to map school",
            details: user_school.errors.full_messages
          }, status: :unprocessable_entity
        end
      end

      # PUT/PATCH /api/v1/user_schools/:id
      def update
        Rails.logger.info "📚 Updating school mapping #{@user_school.id} for user #{@current_user.id}"

        # Validate school_id parameter
        unless params[:school_id].present?
          return render json: {
            error: "School ID is required"
          }, status: :bad_request
        end

        # Find the new school with eager loading
        school = School.includes(:province).find_by(id: params[:school_id])
        unless school
          Rails.logger.error "❌ School not found with ID: #{params[:school_id]}"
          
          return render json: {
            error: "School not found"
          }, status: :not_found
        end

        # Update the mapping
        if @user_school.update(school_id: school.id)
          Rails.logger.info "✅ School updated successfully for user #{@current_user.id} to #{school.name}"
          
          # Clear cache
          clear_user_cache
          
          render json: {
            success: true,
            message: "School updated successfully",
            school_mapped: true,
            school: school_response(@user_school.reload)
          }, status: :ok
        else
          Rails.logger.error "❌ Failed to update school mapping: #{@user_school.errors.full_messages}"
          
          render json: {
            error: "Failed to update school",
            details: @user_school.errors.full_messages
          }, status: :unprocessable_entity
        end
      end

      # DELETE /api/v1/user_schools/:id
      def destroy
        Rails.logger.info "📚 Removing school mapping #{@user_school.id} for user #{@current_user.id}"
        
        school_name = @user_school.school.name
        
        if @user_school.destroy
          Rails.logger.info "✅ School mapping removed for user #{@current_user.id} from #{school_name}"
          
          # Clear cache
          clear_user_cache
          
          render json: {
            success: true,
            message: "School mapping removed successfully",
            school_mapped: false
          }, status: :ok
        else
          Rails.logger.error "❌ Failed to remove school mapping"
          
          render json: {
            error: "Failed to remove school mapping"
          }, status: :unprocessable_entity
        end
      end
  def web_items
    school = School.find_by(id: params[:id])
    return render json: { error: "School not found" }, status: :not_found unless school

    items = Item.where(school_id: school.id, status: [:active, :sold])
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
     def set_user_school
       # Prefer the ID the client sent (if it still exists and belongs to the user)
        @user_school = current_user.user_schools.find_by(id: params[:id])

        # Fallback for stale client-side mapping IDs
        @user_school ||= current_user.user_schools.order(created_at: :desc).first

        unless @user_school
          return render json: { error: "School mapping not found" }, status: :not_found
        end
      end

      def authenticate_user
        token = request.headers["Authorization"]&.split(" ")&.last
        
        unless token
          return render json: { error: "Authorization token required" }, status: :unauthorized
        end

        session = UserSession.find_by(token: token)

        if session && !session.user.deleted?
          @current_user = session.user
          Rails.logger.debug "✅ Authenticated user: #{@current_user.id}"
        else
          Rails.logger.warn "❌ Invalid or expired token"
          render json: { error: "Unauthorized" }, status: :unauthorized
        end
      end

      def school_response(user_school)
        {
          id: user_school.school_id,
          name: user_school.school.name,
          province_id: user_school.school.province_id,
          location_id: user_school.school.location_id,
          school_type: user_school.school.school_type,
          mapping_id: user_school.id,
          mapped_at: user_school.created_at,
          updated_at: user_school.updated_at
        }
      end

      def clear_user_cache
        begin
          # Clear Rails cache
          Rails.cache.delete("user_schools_current_#{@current_user.id}")
          # Clear Redis cache for profile
          redis.del("user_#{@current_user.id}_profile")
          Rails.logger.info "🗑️ Cleared cache for user #{@current_user.id}"
        rescue => e
          Rails.logger.warn "⚠️ Failed to clear cache: #{e.message}"
        end
      end

      def redis
        @redis ||= Redis.new(url: ENV['REDIS_URL'] || 'redis://localhost:6379')
      rescue => e
        Rails.logger.warn "⚠️ Redis connection failed: #{e.message}"
        nil
      end
    end
  end
end