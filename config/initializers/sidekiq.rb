# config/initializers/sidekiq.rb
require 'sidekiq'
require 'sidekiq-cron'

Sidekiq.configure_server do |config|
  config.redis = { url: 'redis://localhost:6379/0' }

  # Timed jobs are off until payments launch.
  # To switch them on, add ENABLE_CRON=true to /etc/skoolswap-staging.env
  Sidekiq::Cron::Job.destroy_all!

  if ENV['ENABLE_CRON'] == 'true'
    schedule = {
      'expire_holds' => {
        'class' => 'ExpireHoldsJob',
        'cron'  => '*/1 * * * *', # Every minute
        'queue' => 'critical',
        'description' => 'Auto-expire holds'
      }
    }

    if Sidekiq::Cron::Job.load_from_hash(schedule)
      Rails.logger.info "✔ Loaded cron jobs: #{Sidekiq::Cron::Job.all.map(&:name)}"
    else
      Rails.logger.error "✖ Failed to load cron jobs!"
    end
  end
end

Sidekiq.configure_client do |config|
  config.redis = { url: 'redis://localhost:6379/0' }
end