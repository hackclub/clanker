# Logins last 30 days, then the person logs in again.
Rails.application.config.session_store :cookie_store, key: "_clanker_session", expire_after: 30.days
