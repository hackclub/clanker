class PagesController < ApplicationController
  # Below these, the numbers on the home page would look sad instead of convincing.
  MIN_SIGNUPS = 100
  MIN_SHIPS = 20

  def home
    @nudge = Nudge.for(current_user) if current_user
    @signups = User.count.then { |count| count if count >= MIN_SIGNUPS }
    @ships = Project.where.not(shipped_at: nil).count.then { |count| count if count >= MIN_SHIPS }
  end

  def start
    return redirect_to(projects_path) if current_user
    session[:plan] = params[:plan] if Plan.keys.include?(params[:plan])
    @plan = Plan.find(session[:plan])
  end

  def continue
    redirect_to projects_path if current_user
  end
end
