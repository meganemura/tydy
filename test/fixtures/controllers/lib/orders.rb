class ApplicationController
end

class StoreController < ApplicationController
end

class OrdersController < StoreController
  def create
    201
  end
end

class ReturnsController < StoreController
end
