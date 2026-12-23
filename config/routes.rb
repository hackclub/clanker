Rails.application.routes.draw do
  root "pages#home"
  get "start", to: "pages#start"

  get "auth/hackclub", to: "sessions#new", as: :login
  get "auth/callback", to: "sessions#callback"
  delete "logout", to: "sessions#destroy"
  get "dev_login", to: "sessions#dev" if Rails.env.development?

  get "hackatime/connect", to: "hackatime#connect", as: :hackatime_connect
  get "hackatime/callback", to: "hackatime#callback"

  resources :projects, except: [ :show, :destroy ] do
    get :ship, on: :member, action: :ship_form
    post :ship, on: :member
    get :feedback, on: :member, action: :feedback_form
    post :feedback, on: :member
    post :sync, on: :collection
    get :screenshot, on: :member, to: "screenshots#show"
  end

  # Ari, where shipped projects get reviewed
  post "webhooks/ari", to: "webhooks/ari#create"
  get "ari/screenshots/:token", to: "ari_screenshots#show", as: :ari_screenshot

  namespace :admin do
    root "projects#index"
    get "user", to: redirect("/admin/users")
    resources :users, only: [ :index ] do
      post :toggle_admin, on: :member
      post :log_out, on: :member
    end
    resources :projects, only: [ :index ] do
      post :approve, on: :member
      post :send_back, on: :member
      post :fulfill, on: :member
      post :send_to_ari, on: :member
    end
  end

  get "survey", to: "surveys#show"
  post "survey", to: "surveys#update"

  get "up" => "rails/health#show", as: :rails_health_check
end
