class ApplicationController
end

class PostsController < ApplicationController
  def index
    []
  end

  def show
    render "posts/page"
  end

  def edit
    1
  end

  def retry
    2
  end

  def archive
    3
  end

  def render(name)
    name
  end
end

class CommentsController < ApplicationController
  def show
    4
  end
end
