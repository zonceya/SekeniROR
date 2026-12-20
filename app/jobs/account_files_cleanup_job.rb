# app/jobs/account_files_cleanup_job.rb
# Deletes the photos of a removed account from storage.
class AccountFilesCleanupJob < ApplicationJob
  queue_as :default

  def perform(blob_ids, keys)
    ActiveStorage::Blob.where(id: blob_ids).find_each do |blob|
      next if ActiveStorage::Attachment.where(blob_id: blob.id).exists?

      blob.purge
    rescue StandardError => e
      Rails.logger.error "Account cleanup: file #{blob.key} NOT deleted: #{e.message}"
    end

    keys.each do |key|
      ActiveStorage::Blob.service.delete(key)
      ActiveStorage::Blob.where(key: key).delete_all
    rescue StandardError => e
      Rails.logger.error "Account cleanup: file #{key} NOT deleted: #{e.message}"
    end
  end
end