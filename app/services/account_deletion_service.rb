# app/services/account_deletion_service.rb
require "net/http"
require "json"

# Permanently deletes a user's account.
#
# Personal data, listings and photos are removed. An empty, anonymous user row
# is kept, because orders, chat rooms and ratings of OTHER users may point to it.
#
#   AccountDeletionService.new(user).preview   # reads only, changes nothing
#   AccountDeletionService.new(user).call      # deletes, cannot be undone
class AccountDeletionService
  # Rows that belong only to this user
  USER_ROWS = {
    "user_sessions" => "user_id", "user_schools" => "user_id", "notifications" => "user_id",
    "favorites" => "user_id", "holds" => "user_id", "user_item_views" => "user_id",
    "purchase_history" => "user_id", "user_ratings" => "user_id", "seller_archive" => "user_id",
    "profiles" => "user_id", "digital_wallets" => "user_id", "chat_messages" => "sender_id",
    "application_logs" => "user_id"
  }.freeze

  # Rows that belong to one listing
  ITEM_ROWS = %w[favorites holds item_tags item_variants promotions purchase_history user_item_views].freeze

  PHOTO_COLUMNS = %w[cover_photo additional_photo label_photo icon].freeze
  SHARED_FOLDERS = %w[demo/ schools brands default].freeze # never delete these files

  def initialize(user)
    @user = user
    @files = []    # photo URLs saved on listings
    @blob_ids = [] # Active Storage files
    @kept = []
  end

  def preview
    items = user_items.to_a
    {
      user: { id: @user.id, email: @user.email, role: @user.role },
      listings: items.size,
      attached_photos: (items + Shop.where(user_id: @user.id).to_a + [@user]).sum { |r| attachments(r)&.count.to_i },
      photo_files: removable_keys(items.flat_map { |i| photo_urls(i) }, items.map(&:id)),
      photos_left_alone: items.flat_map { |i| photo_urls(i) }.uniq.reject do |u|
        u.start_with?(base_url) && removable_keys([u], items.map(&:id)).any?
      end,
      rows: USER_ROWS.each_with_object({}) { |(t, c), h| n = count_rows(t, c, @user.id); h[t] = n if n.positive? },
      other_tables_with_this_user: other_tables
    }
  end

  def call
    raise ArgumentError, "Admin accounts cannot be deleted here" if @user.role == "admin"

    email = @user.email
    uid = @user.firebase_uid
    user_id = @user.id

    User.transaction do
      @user.lock!
      user_items.to_a.each { |item| delete_item(item) }
      delete_shop
      detach_files(@user)
      USER_ROWS.each { |table, column| delete_rows(table, column, user_id) }
      anonymise_user
    end

    # From here the account is gone. A problem below must not undo that.
    clear_redis(user_id)
    delete_firebase_login(email, uid, user_id)
    AccountFilesCleanupJob.perform_later(@blob_ids.uniq, removable_keys(@files, []))

    Rails.logger.info "Account #{user_id} deleted. Kept: #{@kept.inspect}"
    { success: true, kept: @kept }
  end

  private

  def user_items
    shop_ids = Shop.where(user_id: @user.id).pluck(:id)
    Item.where(shop_id: shop_ids)
  end

  def delete_item(item)
    @files.concat(photo_urls(item))
    detach_files(item)

    removed = savepoint do
      ITEM_ROWS.each { |table| delete_rows(table, "item_id", item.id) }
      Item.where(id: item.id).delete_all
    end
    return if removed

    # Something such as an order still needs this row: keep it, but empty it
    @kept << "item #{item.id}"
    blank = { "name" => "Deleted item", "description" => "", "status" => Item.statuses[:archived] }
    PHOTO_COLUMNS.each { |c| blank[c] = nil }
    blank["deleted"] = true
    scrub(Item, item.id, blank)
  end

  def delete_shop
    Shop.where(user_id: @user.id).to_a.each do |shop|
      detach_files(shop)
      next if savepoint { Shop.where(id: shop.id).delete_all }

      @kept << "shop #{shop.id}"
      scrub(Shop, shop.id, "name" => "Deleted shop", "display_name" => "Deleted shop", "description" => "")
    end
  end

  def anonymise_user
    scrub(User, @user.id,
      "name" => "Deleted user",
      "email" => "deleted-#{@user.id}-#{SecureRandom.hex(6)}@deleted.invalid",
      "mobile" => nil, "username" => nil, "password_digest" => nil,
      "firebase_token" => nil, "firebase_uid" => nil, "fcm_token" => nil,
      "external_profile_picture_url" => nil,
      "deleted" => true, "status" => false)
  end

  # ---------- files ----------

  def photo_urls(item)
    PHOTO_COLUMNS.flat_map do |column|
      item.has_attribute?(column) ? item[column].to_s.scan(%r{https?://[^\s"'\\,\]\[]+}) : []
    end.uniq
  end

  def base_url
    (ENV["R2_PUBLIC_BASE_URL"].presence || "https://cdn.skoolswap.co.za").chomp("/") + "/"
  end

  # Only files in our own bucket that no other listing uses
  def removable_keys(urls, ignored_item_ids)
    urls.uniq.select { |u| u.start_with?(base_url) }.reject { |u| used_elsewhere?(u, ignored_item_ids) }
        .map { |u| CGI.unescape(u.delete_prefix(base_url).split("?").first.gsub("+", "%2B")) }
        .reject { |key| key.blank? || SHARED_FOLDERS.any? { |f| key.start_with?(f) } }
        .reject { |key| stored_file_in_use?(key) }
  end

  def used_elsewhere?(url, ignored_item_ids)
    like = "%#{ActiveRecord::Base.sanitize_sql_like(url)}%"
    columns = PHOTO_COLUMNS & Item.column_names
    sql = columns.map { |c| "CAST(#{connection.quote_column_name(c)} AS text) LIKE :like" }.join(" OR ")
    Item.where.not(id: ignored_item_ids).where(sql, like: like).exists?
  end

  def stored_file_in_use?(key)
    blob = ActiveStorage::Blob.find_by(key: key)
    blob.present? && ActiveStorage::Attachment.where(blob_id: blob.id).exists?
  end

  # A UUID listing cannot be matched safely when record_id is a number column:
  # it could match somebody else's photo. In that case leave attachments alone.
  def attachments(record)
    id_type = record.class.columns_hash["id"].type
    link_type = ActiveStorage::Attachment.columns_hash["record_id"].type
    number = %i[integer bigint]
    safe = link_type == :string || id_type == link_type || (number.include?(id_type) && number.include?(link_type))
    return unless safe

    ActiveStorage::Attachment.where(record_type: record.class.name, record_id: record.id)
  end

  def detach_files(record)
    links = attachments(record)
    return unless links

    @blob_ids.concat(links.pluck(:blob_id))
    links.delete_all
  end

  # ---------- database helpers ----------

  def connection
    ActiveRecord::Base.connection
  end

  def column?(table, column)
    connection.data_source_exists?(table) && connection.column_exists?(table, column)
  end

  def count_rows(table, column, value)
    return 0 unless column?(table, column)

    connection.select_value(sql_for("SELECT COUNT(*) FROM", table, column, value)).to_i
  end

  def delete_rows(table, column, value)
    return unless column?(table, column)

    done = savepoint { connection.execute(sql_for("DELETE FROM", table, column, value)) }
    return if done

    raise ActiveRecord::InvalidForeignKey, "#{table} is still in use" if ITEM_ROWS.include?(table) && column == "item_id"

    @kept << table
  end

  def sql_for(start, table, column, value)
    ActiveRecord::Base.sanitize_sql_array(
      ["#{start} #{connection.quote_table_name(table)} WHERE #{connection.quote_column_name(column)} = ?", value]
    )
  end

  def savepoint(&block)
    ActiveRecord::Base.transaction(requires_new: true, &block)
    true
  rescue ActiveRecord::InvalidForeignKey
    false
  end

  def scrub(model, id, values)
    model.where(id: id).update_all(values.slice(*model.column_names))
  end

  def other_tables
    names = %w[user_id sender_id buyer_id seller_id rater_id rated_id]
    connection.tables.sort.each_with_object({}) do |table, found|
      names.each do |column|
        next if USER_ROWS[table] == column || table == "shops" || !column?(table, column)

        n = count_rows(table, column, @user.id)
        found["#{table}.#{column}"] = n if n.positive?
      end
    end
  end

  # ---------- outside the database ----------

  def clear_redis(user_id)
    redis = Redis.new(url: ENV["REDIS_URL"] || "redis://localhost:6379")
    redis.del("user_#{user_id}_profile", "user_#{user_id}_session")
  rescue StandardError => e
    Rails.logger.error "Account #{user_id}: Redis cleanup failed: #{e.message}"
  end

  def delete_firebase_login(email, uid, user_id)
    config = File.read(Rails.root.join("config/firebase_service_account.json"))
    project = JSON.parse(config)["project_id"]
    token = Google::Auth::ServiceAccountCredentials.make_creds(
      json_key_io: StringIO.new(config), scope: "https://www.googleapis.com/auth/identitytoolkit"
    ).fetch_access_token!["access_token"]

    found = firebase_post(project, "accounts:lookup", token, email: [email])
    ids = Array(found["users"]).map { |u| u["localId"] }
    ids << uid if ids.empty? && uid.present?

    ids.uniq.each { |id| firebase_post(project, "accounts:delete", token, localId: id) }
  rescue StandardError => e
    @kept << "firebase login"
    Rails.logger.error "Account #{user_id}: Firebase login NOT deleted, remove it by hand: #{e.message}"
  end

  def firebase_post(project, action, token, body)
    uri = URI("https://identitytoolkit.googleapis.com/v1/projects/#{project}/#{action}")
    request = Net::HTTP::Post.new(uri, "Authorization" => "Bearer #{token}", "Content-Type" => "application/json")
    request.body = body.to_json
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 5) { |h| h.request(request) }
    return JSON.parse(response.body) if response.is_a?(Net::HTTPSuccess)
    return {} if response.body.to_s.include?("USER_NOT_FOUND")

    raise "#{action} returned #{response.code}"
  end
end