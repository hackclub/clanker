Rails.application.routes.draw do
  root "pages#home"
  get "start", to: "start#show"
  post "start", to: "start#create"
  get "continue", to: "pages#continue" # the link people send from their phone to their computer
  post "continue", to: "computer_links#create", as: :computer_link # emails it to them

  get "auth/hackclub", to: "sessions#new", as: :login
  get "auth/callback", to: "sessions#callback"
  delete "logout", to: "sessions#destroy"
  get "dev_login", to: "sessions#dev" if Rails.env.development?

  get "hackatime/connect", to: "hackatime#connect", as: :hackatime_connect
  get "hackatime/callback", to: "hackatime#callback"

  resources :projects, except: :destroy do
    get :ship, on: :member, action: :ship_form
    post :ship, on: :member
    get :feedback, on: :member, action: :feedback_form
    post :feedback, on: :member
    post :sync, on: :collection
    get :screenshot, on: :member, to: "screenshots#show"
  end

  get "submissions/:id/recording", to: "recordings#show", as: :submission_recording

  namespace :admin do
    root "submissions#index"
    get "user", to: redirect("/admin/users")
    get "projects", to: redirect("/admin")
    resources :submissions, only: [ :index, :show ] do
      get :next, on: :collection
      get :drafts, on: :collection
      get :untold, on: :collection
      post :untold, on: :collection, action: :tell_untold
      member do
        %i[claim heartbeat draft approve send_back escalate return_to_queue preview recording resend_dm resend_email clear_fraud pay].each { |action| post action }
        # Reloading after a refused decision asks for the same address again, so go back to the review.
        %i[draft approve send_back escalate return_to_queue clear_fraud pay].each { |action| get action, to: redirect("/admin/submissions/%{id}") }
        delete :claim, action: :release
        put :checklist
        # Panels the review page loads once it's open, since they wait on other services.
        %i[readme github ships].each { |panel| get panel }
      end
    end
    resource :stats, only: [ :show ]
    put "notes/:kind/:id", to: "notes#update", as: :note, constraints: { kind: /project|user/ }
    resources :users, only: [ :index ] do
      post :toggle_admin, on: :member
      post :toggle_reviewer, on: :member
      post :log_out, on: :member
    end
  end

  # For Claude, which reviews projects as drafts. Needs a key.
  match "mcp", to: "mcp#handle", via: [ :get, :post, :delete ]

  get "survey", to: "surveys#show"
  post "survey", to: "surveys#update"

  get "up" => "rails/health#show", as: :rails_health_check
end
