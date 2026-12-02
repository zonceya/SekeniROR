require "fcmpush"

json_path = Rails.root.join("config", "firebase_service_account.json")

if File.exist?(json_path)
  Fcmpush.configure do |config|
    config.json_key_io = File.open(json_path)
  end
  Rails.logger.info("✅ FCM configured from #{json_path}")
else
  Rails.logger.warn("⚠️ Firebase service account JSON not found at #{json_path}")
end