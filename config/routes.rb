Rails.application.routes.draw do
  # Health check for load balancers and uptime monitors.
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      resources :inquiries, only: :create

      namespace :admin do
        resource :session, only: %i[create show destroy]
        resource :stats, only: :show
        resources :inquiries, only: %i[index show update destroy]
      end
    end
  end

  # Any other URL and method: JSON 404. Must stay the last route.
  match "*path", to: "errors#not_found", via: :all, format: false
end
