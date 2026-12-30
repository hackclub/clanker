source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.4", ">= 8.1.4.1"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use sqlite3 as the database for Active Record
gem "pg", "~> 1.5"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]


# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Deploy this application anywhere as a Docker container [https://kamal-deploy.org]
gem "kamal", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # Loads .env (PostHog keys) in development and test
  gem "dotenv-rails"
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"
end
gem "aws-sdk-s3", require: false

# PostHog
gem "posthog-ruby", "~> 3.0", require: "posthog"
gem "posthog-rails", "~> 3.0"
gem "csv"
gem "solid_cache"

gem "opentelemetry-sdk", ">= 1.14"
gem "opentelemetry-logs-sdk", ">= 0.8.1"
gem "opentelemetry-exporter-otlp-logs", ">= 0.7.1"

gem "commonmarker", "~> 2.0"

# The MCP server Claude reviews projects through
gem "mcp", "~> 1.15"

gem "importmap-rails", ">= 2.2"
gem "turbo-rails", ">= 2.0"
gem "stimulus-rails", ">= 1.3"
