Rails.application.routes.draw do
  resources :posts, only: %i[index show] do
    member do
      post :retry
    end
  end
  get "old", to: "posts#archive"
  resources :comments, only: :show
end
