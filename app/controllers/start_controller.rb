# Signing up: their email, the AI they want, the rules, and then Hack Club Auth, which gets the email so they don't type
# it twice. Nothing is saved here. The email and the pick stay in the session until they're in.
class StartController < ApplicationController
  rate_limit to: 20, within: 1.minute, only: :create, with: -> { redirect_to start_path, alert: "Slow down a little and try again." }

  before_action { redirect_to projects_path if current_user }
  before_action { session[:plan] = params[:plan] if Plan.keys.include?(params[:plan]) }
  before_action(only: [ :prize, :rules ]) { redirect_to start_path if session[:email].blank? }

  def show
  end

  def create
    email = params[:email].to_s.strip.downcase
    unless email.length <= 254 && email.match?(URI::MailTo::EMAIL_REGEXP)
      flash.now[:alert] = "That email doesn't look right."
      return render :show, status: :unprocessable_entity
    end

    session[:email] = email
    if User.exists?([ "lower(email) = ?", email ]) # they've seen all this
      # Only a tap can open their real browser, so inside an app they get a button.
      helpers.in_app_browser ? render(:welcome_back) : redirect_to(login_path)
    else
      redirect_to picked_plan ? start_rules_path : start_prize_path
    end
  end

  def prize
  end

  def rules
  end
end
