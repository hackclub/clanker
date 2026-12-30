# Everyone who has logged in: who they are, what they're building, and who can review.
class Admin::UsersController < ApplicationController
  before_action :require_admin!

  def index
    @query = params[:q].to_s.strip
    @users = User.includes(:projects).order(created_at: :desc)
    if @query.present?
      like = "%#{User.sanitize_sql_like(@query)}%"
      @users = @users.where("email ILIKE :q OR name ILIKE :q OR slack_id ILIKE :q", q: like)
    end
    @stuck = User.where("welcome_survey->>'stuck' <> ''")
    @users = @users.merge(@stuck) if params[:stuck] == "1"
    @total = User.count
    @signups = Signup.where(updated_at: Signup::KEEP.ago..).order(updated_at: :desc)
  end

  # Ends every login this person has, on every device.
  def log_out
    user = User.find(params[:id])
    user.increment!(:session_epoch)
    redirect_to admin_users_path, notice: "#{user.display_name} has been logged out everywhere."
  end

  def toggle_reviewer
    user = User.find(params[:id])
    user.update!(reviewer: !user.reviewer?)
    redirect_to admin_users_path, notice: "#{user.display_name} is #{user.reviewer? ? "now" : "no longer"} a reviewer."
  end

  def toggle_admin
    user = User.find(params[:id])
    return redirect_to(admin_users_path, alert: "You can't remove your own admin access.") if user == current_user
    user.update!(admin: !user.admin?)
    redirect_to admin_users_path, notice: "#{user.display_name} is #{user.admin? ? "now" : "no longer"} an admin."
  end
end
