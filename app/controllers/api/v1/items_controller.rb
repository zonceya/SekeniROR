module Api
  module V1
    class ItemsController < ApplicationController
      include Authenticatable
      protect_from_forgery with: :null_session
      skip_before_action :verify_authenticity_token

   before_action :set_item, only: [
  :viewShopItem, :updateItem, :deleteItem,
  :mark_as_sold, :add_images, :remove_image
]

      def index
  items = Item.includes(
    :main_category, :sub_category, :gender, :school,
    :province, :location, :brand, :item_condition, :tags,
    shop: :user,
    item_variants: [:size, :color]
  ).where(deleted: false, status: 'active')

  # Hide items with no images, but keep demo/system items
  with_images = ActiveStorage::Attachment
                  .where(record_type: 'Item', name: 'images')
                  .select(:record_id)
  items = items.where(is_system: true).or(items.where(id: with_images))

        # SEARCH
        if params[:q].present?
          search_term = "%#{params[:q].downcase}%"
          items = items.where(
            "LOWER(name) LIKE ? OR LOWER(description) LIKE ?",
            search_term, search_term
          )
        end

        # FILTERS
        items = items.where(main_category_id: params[:main_category_id]) if params[:main_category_id].present?
        items = items.where(sub_category_id: params[:sub_category_id])   if params[:sub_category_id].present?
        items = items.where(gender_id: params[:gender_id])               if params[:gender_id].present?
        items = items.where(school_id: params[:school_id])               if params[:school_id].present?
        items = items.where(province_id: params[:province_id])           if params[:province_id].present?
        items = items.where(location_id: params[:town_id])               if params[:town_id].present?
        items = items.where(brand_id: params[:brand_id])                 if params[:brand_id].present?

        # SORTING
        case params[:sort]
        when 'price_low'  then items = items.order(price: :asc)
        when 'price_high' then items = items.order(price: :desc)
        else                   items = items.order(created_at: :desc)
        end

        # PAGINATION
        items = items.limit(params[:limit])   if params[:limit]
        items = items.offset(params[:offset]) if params[:offset]

        loaded_items = items.to_a

        items_with_details = loaded_items.map do |item|
          primary_variant = item.item_variants.find(&:is_active?)

          {
            id: item.id,
            name: item.name,
            description: item.description,
            price: item.price.to_f,
            quantity: item.quantity,
            available_quantity: item.available_quantity,
            status: item.status,
            main_category: item.main_category&.name,
            main_category_id: item.main_category_id,
            sub_category: item.sub_category&.name,
            sub_category_id: item.sub_category_id,
            gender: item.gender&.name,
            gender_id: item.gender_id,
            school: item.school&.name,
            school_id: item.school_id,
            size: primary_variant&.size&.name,
            size_id: primary_variant&.size_id,
            color: primary_variant&.color&.name,
            color_id: primary_variant&.color_id,
            image: item.cover_photo,
            images: item.all_image_urls,
            brand: item.brand&.name,
            brand_id: item.brand_id,
            condition: item.item_condition&.name,
            condition_id: item.item_condition_id,
            province: item.province&.name,
            province_id: item.province_id,
            town: item.location&.state_or_region,
            town_id: item.location_id,
            created_at: item.created_at,
            updated_at: item.updated_at,
            shop: {
              id: item.shop&.id,
              name: item.shop&.name,
              display_name: item.shop&.display_name,
              user_id: item.shop&.user_id,
              seller_name: item.shop&.user&.name,
              seller_mobile: item.shop&.user&.mobile
            },
            tags: item.tags.map(&:name)
          }
        end

        render json: {
          success: true,
          items: items_with_details,
          total_count: loaded_items.size,
          filters_applied: {
            q: params[:q],
            main_category_id: params[:main_category_id],
            sub_category_id: params[:sub_category_id],
            gender_id: params[:gender_id],
            school_id: params[:school_id],
            province_id: params[:province_id],
            town_id: params[:town_id],
            brand_id: params[:brand_id]
          }.compact
        }
      end

      # POST /api/v1/items - Add item to current user's shop
      def createItems
        Rails.logger.info "Creating item for user #{@current_user.id}, shop: #{@current_user.shop&.id}"

        shop = @current_user.shop

        if shop.nil?
          Rails.logger.error "User #{@current_user.id} has no shop"
          return render json: {
            success: false,
            error: "You need to have a shop to create items"
          }, status: :unprocessable_entity
        end

        # Validate required fields for ITEM (not variant)
        required_fields = [:name, :description, :main_category_id, :sub_category_id]
        missing_fields = required_fields.select { |field| params[:item][field].blank? }

        if missing_fields.any?
          Rails.logger.error "Missing fields: #{missing_fields}"
          return render json: {
            success: false,
            error: "Missing required fields: #{missing_fields.join(', ')}"
          }, status: :unprocessable_entity
        end

        main_category = MainCategory.find_by(id: params[:item][:main_category_id])
        unless main_category
          Rails.logger.error "Invalid main_category_id: #{params[:item][:main_category_id]}"
          return render json: {
            success: false,
            error: "Invalid main category",
            available_categories: MainCategory.active.pluck(:id, :name)
          }, status: :unprocessable_entity
        end

        sub_category = SubCategory.find_by(id: params[:item][:sub_category_id])
        unless sub_category
          Rails.logger.error "Invalid sub_category_id: #{params[:item][:sub_category_id]}"
          return render json: {
            success: false,
            error: "Invalid sub category",
            available_sub_categories: main_category.sub_categories.active.pluck(:id, :name)
          }, status: :unprocessable_entity
        end

        if sub_category.main_category_id != main_category.id
          Rails.logger.error "Sub category #{sub_category.id} doesn't belong to main category #{main_category.id}"
          return render json: {
            success: false,
            error: "Sub category must belong to the selected main category"
          }, status: :unprocessable_entity
        end

        begin
          variant_params = {
            size_id: params[:item][:size_id],
            color_id: params[:item][:color_id],
            condition_id: params[:item][:item_condition_id],
            price: params[:item][:price],
            quantity: params[:item][:quantity]
          }

          item_params = item_params_for_create.to_h
          item_params = item_params.except(:size_id, :color_id, :item_condition_id, :price, :quantity)
          item_params[:total_quantity] = variant_params[:quantity].to_i if variant_params[:quantity]

          item = shop.items.new(item_params)
          item.item_type_id = nil
          item_params[:status] = 'pending'
          item.status = 'pending'

          if item.save
            Rails.logger.info "Item saved successfully: #{item.id}"

            if variant_params[:size_id].present? || variant_params[:color_id].present? || variant_params[:condition_id].present?
              begin
                item.item_variants.create!(
                  size_id: variant_params[:size_id],
                  color_id: variant_params[:color_id],
                  condition_id: variant_params[:condition_id],
                  price: variant_params[:price],
                  quantity: variant_params[:quantity] || 0,
                  is_active: true
                )
                Rails.logger.info "Item variant created"
              rescue => e
                Rails.logger.error "Failed to create item variant: #{e.message}"
              end
            end

            if params[:item][:tag_ids].present?
              unique_tag_ids = params[:item][:tag_ids].map(&:to_i).uniq

              unique_tag_ids.each do |tag_id|
                if Tag.exists?(id: tag_id)
                  unless item.item_tags.exists?(tag_id: tag_id)
                    item.item_tags.create!(tag_id: tag_id)
                  end
                end
              end
            end

          image_urls = []
          if params[:item] && params[:item][:images].present?
            results = ImageUploadService.upload_item_images(
              item,
              params[:item][:images]
            )
            failed = results.reject { |r| r[:success] }
            if failed.any?
              item.update!(deleted: true)   # don't leave orphan
              return render json: {
                success: false,
                error: "Image upload failed: #{failed.map { |f| f[:error] }.join(', ')}"
              }, status: :unprocessable_entity
            end
            item.update!(status: 'active')
            image_urls = item.generate_item_image_urls
          end

          # Bust home feed cache so new item + images appear immediately
          invalidate_home_feed_cache(item.school_id)

            render json: {
              success: true,
              message: "Item created successfully",
              item: {
                id: item.id,
                name: item.name,
                description: item.description,
                main_category_id: item.main_category_id,
                main_category_name: main_category.name,
                sub_category_id: item.sub_category_id,
                sub_category_name: sub_category.name,
                gender_id: item.gender_id,
                gender_name: item.gender&.name,
                school_id: item.school_id,
                school_name: item.school&.name,
                brand_id: item.brand_id,
                brand_name: item.brand&.name,
                province_id: item.province_id,
                province_name: item.province&.name,
                town_id: item.location_id,
                town_name: item.location&.state_or_region || item.location&.town&.name,
                shop_id: item.shop_id,
                shop_name: shop.name,
                created_at: item.created_at,
                updated_at: item.updated_at,
                tags: item.tags.pluck(:name),
                tag_ids: item.tags.pluck(:id)
              },
              variants: item.item_variants.map do |variant|
                {
                  id: variant.id,
                  size_id: variant.size_id,
                  size_name: variant.size&.name,
                  color_id: variant.color_id,
                  color_name: variant.color&.name,
                  condition_id: variant.condition_id,
                  condition_name: variant.condition&.name,
                  price: variant.price&.to_f,
                  quantity: variant.quantity,
                  sku: variant.sku
                }
              end,
              images: image_urls
            }, status: :created

          else
            Rails.logger.error "Item save failed: #{item.errors.full_messages}"
            render json: {
              success: false,
              error: "Failed to create item",
              errors: item.errors.full_messages
            }, status: :unprocessable_entity
          end

        rescue => e
          Rails.logger.error "Exception in createItems: #{e.message}"
          render json: {
            success: false,
            error: "Server error: #{e.message}"
          }, status: :internal_server_error
        end
      end

      def item_params_for_create
        params.require(:item).permit(
          :name, :description,
          :main_category_id, :sub_category_id,
          :gender_id, :school_id, :brand_id,
          :province_id, :location_id, :label, :status,
          :images,
          tag_ids: []
        )
      end

      def item_params
        params.require(:item).permit(
          :name, :description, :price, :quantity,
          :size_id, :color_id, :item_condition_id,
          :main_category_id, :sub_category_id,
          :gender_id, :school_id, :brand_id,
          :province_id, :location_id, :label, :status,
          :images,
          tag_ids: []
        )
      end
      
      def add_images
        item = Item.find_by(id: params[:id], deleted: false)

        if item.nil?
          return render json: {
            success: false,
            error: "Item not found"
          }, status: :not_found
        end

        if item.shop.user_id != @current_user.id
          return render json: {
            success: false,
            error: "Not authorized"
          }, status: :unauthorized
        end

        unless params[:images].present?
          return render json: {
            success: false,
            error: "No images provided"
          }, status: :unprocessable_entity
        end

        total_images = item.images.count + Array(params[:images]).count
        if total_images > 3
          return render json: {
            success: false,
            error: "Cannot add images. Maximum 3 images allowed. Current: #{item.images.count}"
          }, status: :unprocessable_entity
        end

      begin
  results = ImageUploadService.upload_item_images(item, params[:images])
  failed = results.reject { |r| r[:success] }
  if failed.any?
    return render json: {
      success: false,
      error: "Image upload failed: #{failed.map { |f| f[:error] }.join(', ')}"
    }, status: :unprocessable_entity
  end

  item.reload
  item.update!(status: 'active') if item.status == 'pending' && item.images.attached?
  image_urls = item.generate_item_image_urls
  invalidate_home_feed_cache(item.school_id)
  render json: {
    success: true,
    message: "Images added successfully",
    total_images: item.images.count,
    images: image_urls
  }, status: :ok
rescue => e
          Rails.logger.error "❌ Image upload failed: #{e.message}"
          render json: {
            success: false,
            error: "Image upload failed: #{e.message}"
          }, status: :internal_server_error
        end
      end
      def attach_images_by_url
        item = Item.find_by(id: params[:id], deleted: false)

        if item.nil?
          return render json: {
            success: false,
            error: "Item not found"
          }, status: :not_found
        end

        # Check authorization
        if item.shop.user_id != @current_user.id
          return render json: {
            success: false,
            error: "Not authorized"
          }, status: :unauthorized
        end

        # Get image URLs from params
        image_urls = params[:image_urls] || []

        if image_urls.empty?
          return render json: {
            success: false,
            error: "No image URLs provided"
          }, status: :unprocessable_entity
        end

        # Check image limit
        total_images = item.images.count + image_urls.size
        if total_images > 3
          return render json: {
            success: false,
            error: "Cannot exceed 3 images total. Current: #{item.images.count}"
          }, status: :unprocessable_entity
        end

        # ── ADDED: restrict fetches to our own R2 public host (SSRF guard)
        allowed_host = begin
          ENV['R2_PUBLIC_BASE_URL'].present? ? URI.parse(ENV['R2_PUBLIC_BASE_URL']).host : nil
        rescue URI::InvalidURIError
          nil
        end

        attached_images = []
        failed_images = []

        image_urls.each_with_index do |url, index|
          begin
            parsed = URI.parse(url)

            # ── ADDED: host/scheme checks
            if allowed_host.present? && parsed.host != allowed_host
              failed_images << { url: url, error: "Host not allowed" }
              next
            end
            if parsed.scheme != 'https'
              failed_images << { url: url, error: "Only https allowed" }
              next
            end

            # Download image from URL
            downloaded_image = URI.open(url, open_timeout: 5, read_timeout: 10)

            # Generate filename
            filename = File.basename(parsed.path)
            if filename.blank? || !filename.include?('.')
              filename = "image_#{index + 1}.jpg"
            end

            # Attach to ActiveStorage
            item.images.attach(
              io: downloaded_image,
              filename: filename,
              content_type: downloaded_image.content_type || "image/jpeg"
            )

            attached_images << {
              url: url,
              filename: filename,
              id: item.images.last.id
            }

            Rails.logger.info "✅ Attached image #{index + 1}: #{filename}"

          rescue OpenURI::HTTPError => e
            error_msg = "HTTP error: #{e.message}"
            Rails.logger.error "❌ Failed to download image from #{url}: #{error_msg}"
            failed_images << { url: url, error: error_msg }

          rescue SocketError => e
            error_msg = "Network error: #{e.message}"
            Rails.logger.error "❌ Network error for #{url}: #{error_msg}"
            failed_images << { url: url, error: error_msg }

          rescue => e
            error_msg = "Unknown error: #{e.message}"
            Rails.logger.error "❌ Failed to attach image from #{url}: #{error_msg}"
            failed_images << { url: url, error: error_msg }
          end
        end

        # Reload item to get fresh image associations
        item.reload

        render json: {
          success: true,
          message: "Attached #{attached_images.size} images",
          attached_count: attached_images.size,
          failed_count: failed_images.size,
          attached_images: attached_images,
          failed_images: failed_images,
          total_images: item.images.count,
          images: item.generate_item_image_urls   # ── CHANGED
        }, status: :ok
      end

      def remove_image
        item = Item.find_by(id: params[:id], deleted: false)

        if item.nil?
          return render json: { error: "Item not found" }, status: :not_found
        end

        if item.shop.user_id != @current_user.id
          return render json: { error: "Not authorized" }, status: :unauthorized
        end

        image_attachment = item.images.find_by(id: params[:image_id])

        if image_attachment.nil?
          return render json: { error: "Image not found" }, status: :not_found
        end

        image_attachment.purge
        ImageUploadService.clear_record_image_cache(item, :images)
        invalidate_home_feed_cache(item.school_id)
        render json: {
          success: true,
          message: "Image removed successfully",
          remaining_images: item.reload.images.count
        }, status: :ok
      end

      # ── CHANGED: use strong params instead of to_unsafe_h
      def updateItem
        if @item.shop.user_id != @current_user.id
          return render json: {
            success: false,
            error: "Not authorized"
          }, status: :unauthorized
        end

        begin
          ActiveRecord::Base.transaction do
            # Remove variant-specific fields from item params
            variant_params = {
              size_id: params[:item][:size_id],
              color_id: params[:item][:color_id],
              condition_id: params[:item][:item_condition_id],
              price: params[:item][:price],
              quantity: params[:item][:quantity]
            }.compact

            # Only update Item with non-variant fields
            if params[:item].present?
              # ── CHANGED: was params[:item].to_unsafe_h — allowed setting
              #             shop_id, deleted, is_system, view_count, etc.
              item_update_data = item_params_for_update.to_h.except(
                :size_id, :color_id, :item_condition_id, :price, :quantity, :tag_ids
              )

              if item_update_data.present?
                @item.update!(item_update_data)
              end

              # Update or create variant with color_id
              if variant_params.any?
                variant = @item.item_variants.find_or_initialize_by(is_active: true)
                variant.update!(variant_params)
              end
            end

            # Update tags if provided
            if params[:item].present? && params[:item][:tag_ids].present?
              update_item_tags
            end

           
            handle_image_operations if image_operations_present?
            handle_image_replacement if params[:replace_images].present?
          end
          invalidate_home_feed_cache(@item.school_id)
          render json: {
            success: true,
            message: "Item updated successfully",
            item: format_item_response(@item.reload)
          }

        rescue => e
          Rails.logger.error "Update failed: #{e.message}"
          render json: {
            success: false,
            error: "Update failed: #{e.message}"
          }, status: :unprocessable_entity
        end
      end

      def shop_items
        shop = current_user.shop

        if shop.nil?
          return render json: { error: "Shop not found" }, status: :not_found
        end

        items = shop.items.where(deleted: false)
                     .includes(:main_category, :sub_category, :gender, :item_variants)

        # Apply filters if provided
        items = items.where(main_category_id: params[:main_category_id]) if params[:main_category_id].present?
        items = items.where(sub_category_id: params[:sub_category_id]) if params[:sub_category_id].present?
        items = items.where(gender_id: params[:gender_id]) if params[:gender_id].present?

        # Sort by newest if requested
        if params[:sort] == 'newest'
          items = items.order(created_at: :desc)
        end

        items_with_images = items.map do |item|
          primary_variant = item.item_variants.find(&:is_active?)

          {
            id: item.id,
            name: item.name,
            description: item.description,
            price: primary_variant&.price&.to_f || item.price.to_f,
            quantity: primary_variant&.quantity || item.quantity,
            available_quantity: item.available_quantity,
            status: item.status,
            view_count: item.view_count,
            main_category: item.main_category&.name,
            main_category_id: item.main_category_id,
            sub_category: item.sub_category&.name,
            sub_category_id: item.sub_category_id,
            gender: item.gender&.name,
            gender_id: item.gender_id,
            created_at: item.created_at,
            images: item.all_image_urls
          }
        end

        render json: {
          success: true,
          shop: {
            id: shop.id,
            name: shop.name,
            display_name: shop.display_name,
            seller_name: shop.user.name
          },
          items: items_with_images
        }
      end

      # OPTIMIZED SHOW METHOD - NO N+1 QUERIES
      # ── CHANGED: nil check before track_item_view (was crashing on missing items)
      def show
        # Eager load everything needed
        item = Item.includes(
          :main_category, :sub_category, :gender, :school,
          :province, :location, :brand, :item_condition, :tags,
          shop: :user,
          item_variants: [:size, :color, :condition]
        ).find_by(id: params[:id], deleted: false)

        if item.nil?
          return render json: { error: "Item not found" }, status: :not_found
        end

        # ── CHANGED: moved after the nil check
        track_item_view(item)

        primary_variant = item.item_variants.find(&:is_active?)

        render json: {
          success: true,
          item: {
            id: item.id,
            name: item.name,
            description: item.description,
            price: item.price.to_f,
            quantity: item.quantity,
            available_quantity: item.available_quantity,
            status: item.status,
            is_system: item.is_system,  
            main_category: item.main_category&.as_json,
            sub_category: item.sub_category&.as_json,
            gender: item.gender&.as_json,
            school: {
              id: item.school&.id,
              name: item.school&.name,
              logo_url: item.school&.logo_url
            },
            size: primary_variant&.size&.as_json,
            color: primary_variant&.color&.as_json,
            condition: primary_variant&.condition&.as_json || item.item_condition&.as_json,
            brand: item.brand&.as_json,
            province: item.province&.as_json,
            town: item.location&.as_json,
            created_at: item.created_at,
            updated_at: item.updated_at,
            view_count: item.view_count,
            shop: {
              id: item.shop&.id,
              name: item.shop&.name,
              display_name: item.shop&.display_name,
              user_id: item.shop&.user_id,
              seller_name: item.shop&.user&.name,
              seller_mobile: item.shop&.user&.mobile
            },
            cover_photo: item.cover_photo,
            images: item.all_image_urls,
            tags: item.tags.as_json,
            variants: item.item_variants.where(is_active: true).map do |variant|
              {
                id: variant.id,
                size_id: variant.size_id,
                size_name: variant.size&.name,
                color_id: variant.color_id,
                color_name: variant.color&.name,
                condition_id: variant.condition_id,
                condition_name: variant.condition&.name,
                price: variant.price.to_f,
                quantity: variant.quantity,
                is_active: variant.is_active
              }
            end
          }
        }
      end

      def my_shop_items
        shop = @current_user.shop

        if shop.nil?
          return render json: { error: "You don't have a shop" }, status: :not_found
        end

        items = shop.items.where(deleted: false)
                     .includes(:main_category, :sub_category, :gender, :school, :brand, :item_condition, :province, :location, :tags, item_variants: [:size, :color])

        items = items.where(main_category_id: params[:main_category_id]) if params[:main_category_id].present?
        items = items.where(sub_category_id: params[:sub_category_id]) if params[:sub_category_id].present?
        items = items.where(status: params[:status]) if params[:status].present?

        items_with_details = items.map do |item|
          primary_variant = item.item_variants.find(&:is_active?)

          {
            id: item.id,
            name: item.name,
            description: item.description,
            price: item.price.to_f,
            quantity: item.quantity,
            available_quantity: item.available_quantity,
            status: item.status,
            main_category: item.main_category&.name,
            main_category_id: item.main_category_id,
            sub_category: item.sub_category&.name,
            sub_category_id: item.sub_category_id,
            gender: item.gender&.name,
            school: item.school&.name,
            size: primary_variant&.size&.name,
            color: primary_variant&.color&.name,
            brand: item.brand&.name,
            condition: item.item_condition&.name,
            province: item.province&.name,
            town: item.location&.name,
            created_at: item.created_at,
            updated_at: item.updated_at,
            images: item.all_image_urls,
            tags: item.tags.pluck(:name)
          }
        end

        render json: {
          success: true,
          shop: {
            id: shop.id,
            name: shop.name,
            display_name: shop.display_name
          },
          items: items_with_details,
          stats: {
            total_items: items.count,
            active_items: items.where(status: 'active').count,
            sold_items: items.where(status: 'sold').count,
            inactive_items: items.where(status: 'inactive').count
          }
        }
      end

      def viewAllShopItems
        items = Item.where(deleted: false)
        render json: items
      end

      def viewShopItem
        primary_variant = @item.item_variants.find(&:is_active?)

        render json: {
          success: true,
          item: {
            id: @item.id,
            name: @item.name,
            description: @item.description,
            price: primary_variant&.price&.to_f || 0.0,
            total_quantity: primary_variant&.quantity || @item.total_quantity,
            status: @item.status,
            created_at: @item.created_at,
            updated_at: @item.updated_at,
            shop: {
              id: @item.shop.id,
              user_id: @item.shop.user_id,
              name: @item.shop.name,
              seller_name: @item.shop.user.name,
              seller_mobile: @item.shop.user.mobile
            },
            main_category: { id: @item.main_category&.id, name: @item.main_category&.name },
            sub_category: { id: @item.sub_category&.id, name: @item.sub_category&.name },
            gender: { id: @item.gender&.id, name: @item.gender&.name },
            school: { id: @item.school&.id, name: @item.school&.name },
            province: { id: @item.province&.id, name: @item.province&.name },
            town: { id: @item.location&.id, name: @item.location&.state_or_region || @item.location&.town&.name },
            brand: { id: @item.brand&.id, name: @item.brand&.name },
            size: primary_variant&.size&.as_json(only: [:id, :name]),
            color: primary_variant&.color&.as_json(only: [:id, :name]),
            condition: primary_variant&.condition&.as_json(only: [:id, :name]),
            tags: @item.tags.map { |tag| { id: tag.id, name: tag.name } },
            images: @item.all_image_urls,
            variants: @item.item_variants.where(is_active: true).map do |variant|
              {
                id: variant.id,
                size_id: variant.size_id,
                size_name: variant.size&.name,
                color_id: variant.color_id,
                color_name: variant.color&.name,
                condition_id: variant.condition_id,
                condition_name: variant.condition&.name,
                price: variant.price.to_f,
                quantity: variant.quantity
              }
            end
          }
        }
      end

      def deleteItem
        if @item.shop.user_id != @current_user.id
          return render json: {
            success: false,
            error: "Not authorized"
          }, status: :unauthorized
        end

        if @item.update(deleted: true)
           invalidate_home_feed_cache(@item.school_id)
          render json: {
            success: true,
            message: 'Item soft-deleted successfully'
          }, status: :ok
        else
          render json: {
            success: false,
            errors: @item.errors.full_messages
          }, status: :unprocessable_entity
        end
      end

      def mark_as_sold
        if @item.shop.user_id != @current_user.id
          return render json: {
            success: false,
            error: "Not authorized"
          }, status: :unauthorized
        end

        if @item.update(status: 'sold')
          invalidate_home_feed_cache(@item.school_id)
          render json: {
            success: true,
            message: "Item marked as sold",
            item: @item
          }
        else
          render json: {
            success: false,
            errors: @item.errors.full_messages
          }, status: :unprocessable_entity
        end
      end

      def reserve_item
        item = Item.find(params[:id])

        if item.deleted? || item.status != 'active'
          return render json: {
            success: false,
            error: "Item is not available for reservation"
          }, status: :unprocessable_entity
        end

        if item.reserved < item.quantity
          item.increment!(:reserved)
          render json: {
            success: true,
            message: 'Item reserved',
            available_quantity: item.available_quantity
          }, status: :ok
        else
          render json: {
            success: false,
            error: "Item is fully reserved"
          }, status: :unprocessable_entity
        end
      end

      def hold
        item = Item.find_by(id: params[:id], deleted: false)

        unless item
          return render json: {
            success: false,
            error: "Item not found"
          }, status: :not_found
        end

        if item.reserved < item.quantity
          item.increment!(:reserved)
          render json: {
            success: true,
            message: 'Item placed on hold',
            reserved_count: item.reserved,
            available: item.available_quantity
          }
        else
          render json: {
            success: false,
            error: "Item is fully reserved"
          }, status: :unprocessable_entity
        end
      end

      def release
        item = Item.find_by(id: params[:id], deleted: false)

        unless item
          return render json: {
            success: false,
            error: "Item not found"
          }, status: :not_found
        end

        if item.reserved > 0
          item.decrement!(:reserved)
          render json: {
            success: true,
            message: 'Item released from hold',
            reserved_count: item.reserved,
            available: item.available_quantity
          }
        else
          render json: {
            success: false,
            error: "No reservations to release"
          }, status: :unprocessable_entity
        end
      end

      private

      def track_item_view(item)
        UserItemView.track(
          @current_user&.id,
          item.id,
          item.school_id,
          'item_detail',
          session.id
        )
      end

      def set_item
        @item = Item.find_by(id: params[:id], deleted: false)

        unless @item
          render json: {
            success: false,
            error: "Item not found"
          }, status: :not_found
          return false
        end
      end

     def invalidate_home_feed_cache(school_id)
  return unless defined?($redis) && $redis && school_id.present?
  $redis.scan_each(match: "school:#{school_id}:*") { |k| $redis.del(k) }
end

      def update_item_attributes
        update_data = item_params_for_update.to_h
        update_data.except!(:images, :tag_ids)

        if update_data.present?
          unless @item.update(update_data)
            raise StandardError, @item.errors.full_messages.join(", ")
          end
        end
      end

      def update_item_tags
        unique_tag_ids = params[:item][:tag_ids].map(&:to_i).uniq
        @item.item_tags.destroy_all

        unique_tag_ids.each do |tag_id|
          if Tag.exists?(id: tag_id)
            @item.item_tags.create!(tag_id: tag_id)
          end
        end
      end

      def handle_image_operations
        if params[:remove_image_ids].present?
          remove_specific_images
        end

        if params[:add_images].present?
          add_new_images
        end
      end

      def remove_specific_images
        image_ids = Array(params[:remove_image_ids]).map(&:to_i)

        image_ids.each do |image_id|
          image = @item.images.find_by(id: image_id)
          if image
            image.purge
          end
        end
      end

      def add_new_images
        new_images = Array(params[:add_images])

        total_after_add = @item.images.count + new_images.size
        if total_after_add > 3
          raise StandardError, "Cannot exceed 3 images total. Currently have #{@item.images.count}"
        end

        results = ImageUploadService.upload_item_images(@item, new_images)

        failed = results.select { |r| !r[:success] }
        if failed.any?
          raise StandardError, "Failed to upload images: #{failed.map { |f| f[:error] }.join(', ')}"
        end
      end

      def handle_image_replacement
        new_images = Array(params[:replace_images])

        if new_images.size > 3
          raise StandardError, "Cannot exceed 3 images"
        end

        @item.images.purge

        if new_images.any?
          results = ImageUploadService.upload_item_images(@item, new_images)

          failed = results.select { |r| !r[:success] }
          if failed.any?
            raise StandardError, "Failed to upload images: #{failed.map { |f| f[:error] }.join(', ')}"
          end
        end
      end

      def image_operations_present?
        params[:remove_image_ids].present? || params[:add_images].present?
      end

      def item_params_for_update
        params.require(:item).permit(
          :name, :description, :price, :quantity,
          :size_id, :color_id, :item_condition_id,
          :main_category_id, :sub_category_id,
          :gender_id, :school_id, :brand_id,
          :province_id, :location_id, :label, :status,
          tag_ids: []
        )
      end

      def format_item_response(item)
        primary_variant = item.item_variants.find(&:is_active?)

        {
          id: item.id,
          name: item.name,
          description: item.description,
          price: primary_variant&.price&.to_f || item.price.to_f,
          quantity: primary_variant&.quantity || item.quantity,
          available_quantity: item.available_quantity,
          status: item.status,
          main_category_id: item.main_category_id,
          main_category_name: item.main_category&.name,
          sub_category_id: item.sub_category_id,
          sub_category_name: item.sub_category&.name,
          gender_id: item.gender_id,
          gender_name: item.gender&.name,
          school_id: item.school_id,
          school_name: item.school&.name,
          size_id: primary_variant&.size_id,
          size_name: primary_variant&.size&.name,
          color_id: primary_variant&.color_id,
          color_name: primary_variant&.color&.name,
          brand_id: item.brand_id,
          brand_name: item.brand&.name,
          condition_id: primary_variant&.condition_id,
          condition_name: primary_variant&.condition&.name,
          province_id: item.province_id,
          province_name: item.province&.name,
          town_id: item.location_id,
          town_name: item.location&.state_or_region || item.location&.town&.name,
          images: item.all_image_urls,
          tags: item.tags.map { |tag| { id: tag.id, name: tag.name } },
          created_at: item.created_at,
          updated_at: item.updated_at
        }
      end

      # ── DELETED: generate_item_image_urls (now on the Item model)
      # ── DELETED: generate_presigned_url (now on the Item model)
    end
  end
end