# typed: strict
# frozen_string_literal: true

module Users
  class OmniauthCallbacksController < Devise::OmniauthCallbacksController
    extend T::Sig

    include Devise::Controllers::Rememberable
    # For sorbet
    include Devise::Controllers::Helpers

    sig { void }
    def github
      return refuse_sign_up if SiteSetting.read_only_mode && !existing_account?

      new_sign_up = User.find_by(nickname: request.env["omniauth.auth"].info.nickname).blank?

      user = User.find_for_github_oauth(request.env["omniauth.auth"], current_user)
      @user = T.let(user, T.nilable(User))
      # Keep people signed in
      remember_me(user)

      user.watch_all_owners if new_sign_up

      flash[:notice] = render_to_string(partial: "users/sign_in_message")
      sign_in_and_redirect user, event: :authentication # this will throw if @user is not activated
    end

    private

    # Matches on the same two values as User.find_for_github_oauth, which makes a new account if there's no match
    sig { returns(T::Boolean) }
    def existing_account?
      auth = request.env["omniauth.auth"]
      User.exists?(provider: auth.provider, uid: auth.uid)
    end

    # An account made while the site is read-only could be lost when we move servers
    sig { void }
    def refuse_sign_up
      redirect_to root_path, alert: t("users.sign_up_refused")
    end
  end
end
