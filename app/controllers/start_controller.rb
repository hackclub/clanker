# Signing up: their email, the AI they want, the rules, and then Hack Club Auth, which gets the email so they don't type
# it twice. The email is kept (Signup) until they're in, so we can remind people who stop halfway.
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

    # Under 13 there are stricter laws about keeping someone's email, so ask before saving it.
    if params[:teen] != "1"
      flash.now[:alert] = "Clanker is for people 13 to 18. Check the box if that's you."
      return render :show, status: :unprocessable_entity
    end

    session[:email] = email
    known = User.exists?([ "lower(email) = ?", email ])
    capture_event("signup_email_entered", { known: known, picked_plan: session[:plan] }.compact)
    if known # they've seen all this
      redirect_to login_path
    else
      Signup.remember(email, plan: session[:plan])
      redirect_to picked_plan ? start_rules_path : start_prize_path
    end
  end

  def prize
  end

  def rules
    Signup.where(email: session[:email]).update_all(plan: session[:plan]) if session[:plan]
    capture_event("signup_rules_viewed", { picked_plan: session[:plan] }.compact)
  end
end
