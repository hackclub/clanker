# Optional questions about the person, offered after they answer the feedback questions.
class SurveysController < ApplicationController
  before_action :require_user!

  def show
  end

  def update
    answers = params.fetch(:survey, {}).permit(*User::WELCOME_QUESTIONS.keys).to_h.transform_values(&:strip).compact_blank
    if answers.any?
      current_user.update!(welcome_survey: current_user.welcome_survey.merge(answers))
      capture_event("survey_submitted", { questions_answered: answers.size })
    end
    redirect_to projects_path, notice: (answers.any? ? "Thanks for telling us about yourself!" : nil)
  end
end
