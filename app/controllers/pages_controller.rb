class PagesController < ApplicationController
  def home
  end

  def start
    redirect_to projects_path if current_user
  end
end
