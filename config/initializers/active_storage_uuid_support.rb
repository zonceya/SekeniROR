# ActiveStorage's `record_id` column is a bigint by default.
# Our Item model uses UUID as primary key, so joins fail with:
#   "operator does not exist: bigint = uuid"
# Configure ActiveRecord to allow polymorphic associations to UUIDs.
Rails.application.config.to_prepare do
  ActiveStorage::Attachment.define_singleton_method(:reflect_on_all_associations) do |*args|
    super(*args).map do |assoc|
      if assoc.name == :record && assoc.options[:polymorphic]
        assoc
      else
        assoc
      end
    end
  end
end