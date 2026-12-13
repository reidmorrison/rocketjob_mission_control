module RocketJobMissionControl
  class DirmonEntriesController < RocketJobMissionControl::ApplicationController
    before_action :find_entry_or_redirect, except: %i[index disabled enabled failed pending new create]
    before_action :authorize_read, only: %i[index disabled enabled failed pending]
    before_action :show_sidebar

    rescue_from AccessGranted::AccessDenied do |exception|
      raise exception if Rails.env.local?

      redirect_back_or_to(
        dirmon_entries_path,
        allow_other_host: false,
        flash:            {danger: "Access not authorized."},
        status:           :see_other
      )
    end

    def index
      @data_table_url = dirmon_entries_url(format: "json")
      render_datatable(RocketJob::DirmonEntry.all, "All")
    end

    def disabled
      @data_table_url = disabled_dirmon_entries_url(format: "json")
      render_datatable(RocketJob::DirmonEntry.disabled, "Disabled")
    end

    def enabled
      @data_table_url = enabled_dirmon_entries_url(format: "json")
      render_datatable(RocketJob::DirmonEntry.enabled, "Enabled")
    end

    def failed
      @data_table_url = failed_dirmon_entries_url(format: "json")
      render_datatable(RocketJob::DirmonEntry.failed, "Failed")
    end

    def pending
      @data_table_url = pending_dirmon_entries_url(format: "json")
      render_datatable(RocketJob::DirmonEntry.pending, "Pending")
    end

    def show
    end

    def new
      @dirmon_entry             = RocketJob::DirmonEntry.new(dirmon_params)
      @previous_job_class_names = RocketJob::DirmonEntry.distinct(:job_class_name)

      return unless dirmon_params[:job_class_name] && !@dirmon_entry.job_class

      @dirmon_entry.errors.add(:job_class_name, "Invalid Job Class")
    end

    def edit
      authorize! :edit, @dirmon_entry
    end

    def create
      authorize! :create, RocketJob::DirmonEntry
      @dirmon_entry = RocketJob::DirmonEntry.new(dirmon_params)

      if (properties = params[:rocket_job_dirmon_entry][:properties])
        @dirmon_entry.properties = JobSanitizer.sanitize(properties, @dirmon_entry.job_class, @dirmon_entry, false)
      end

      if @dirmon_entry.errors.empty? && @dirmon_entry.save
        redirect_to(dirmon_entry_path(@dirmon_entry))
      else
        render :new, status: FORM_ERROR_STATUS
      end
    end

    def update
      authorize! :update, @dirmon_entry
      entry_params     = params[:rocket_job_dirmon_entry]
      sanitized_params = DirmonSanitizer.sanitize(entry_params, @dirmon_entry.job_class, @dirmon_entry)

      sanitized_params[:properties] =
        DirmonSanitizer.update_properties(entry_params[:properties], sanitized_params[:properties], @dirmon_entry)

      if @dirmon_entry.errors.empty? && @dirmon_entry.update(sanitized_params)
        redirect_to(rocket_job_mission_control.dirmon_entry_path(@dirmon_entry))
      else
        render :edit, status: FORM_ERROR_STATUS
      end
    end

    def destroy
      authorize! :destroy, @dirmon_entry
      @dirmon_entry.destroy
      redirect_to(dirmon_entries_path, status: :see_other)
    end

    # When you click on the Copy button,
    # the copy method loads the Dirmon Entity attributes in Copy Dirmon Entry Page
    def copy
      authorize! :copy, @dirmon_entry
    end

    # When you click on the replicate button,
    # the replicate method clones the existing Dirmon Entity
    def replicate
      authorize! :replicate, @dirmon_entry
      dirmon_entry_replicate = @dirmon_entry.replicate

      if (properties = params[:rocket_job_dirmon_entry][:properties])
        sanitized = DirmonSanitizer.sanitize_properties(properties, dirmon_entry_replicate.job_class, @dirmon_entry)
        # The sanitizer adds an error, such as for a schema that is not valid JSON, to the entry that the form shows,
        # and leaves the value out, which would remove the saved one from the copy. The Copy form then shows the
        # entry's saved properties again, as the Edit form does.
        if @dirmon_entry.errors.empty?
          dirmon_entry_replicate.properties = DirmonSanitizer.update_properties(properties, sanitized, @dirmon_entry)
        end
      end

      if @dirmon_entry.errors.empty? && dirmon_entry_replicate.update(dirmon_params)
        redirect_to(rocket_job_mission_control.dirmon_entry_path(dirmon_entry_replicate))
      else
        dirmon_params.each { |k, v| @dirmon_entry.send("#{k}=", v) }
        @dirmon_entry.properties = dirmon_entry_replicate.properties
        @dirmon_entry.errors.merge!(dirmon_entry_replicate.errors)
        render :copy, status: FORM_ERROR_STATUS
      end
    end

    def enable
      authorize! :enable, @dirmon_entry

      if @dirmon_entry.may_enable?
        @dirmon_entry.enable!
        redirect_to(rocket_job_mission_control.dirmon_entry_path(@dirmon_entry), status: :see_other)
      else
        state_not_changed(:enable)
      end
    rescue Mongoid::Errors::Validations
      state_not_changed(:enable)
    end

    def disable
      authorize! :disable, @dirmon_entry

      if @dirmon_entry.may_disable?
        @dirmon_entry.disable!
        redirect_to(rocket_job_mission_control.dirmon_entry_path(@dirmon_entry), status: :see_other)
      else
        state_not_changed(:disable)
      end
    rescue Mongoid::Errors::Validations
      state_not_changed(:disable)
    end

    private

    # Shows the entry again with why the supplied event did not change its state: the entry is not valid, such as one
    # whose job class was removed, or one saved with an option that Rocket Job 8 removed, since Rocket Job checks an
    # entry whenever it is saved, which its errors say; or else its state does not allow the event, such as enabling an
    # entry that was enabled in another tab. Rendered with FORM_ERROR_STATUS, since Turbo ignores a 200 response to an
    # action link, so the message would never appear.
    def state_not_changed(event)
      reason             = @dirmon_entry.errors.full_messages.to_sentence.presence ||
                           t("dirmon_entry.state", state: @dirmon_entry.state)
      flash.now[:danger] = "#{t("dirmon_entry.#{event}.failure")} #{reason}"
      render(:show, status: FORM_ERROR_STATUS)
    end

    def authorize_read
      authorize! :read, RocketJob::DirmonEntry
    end

    def show_sidebar
      @dirmon_sidebar = true
    end

    def find_entry_or_redirect
      return if (@dirmon_entry = RocketJob::DirmonEntry.where(id: params[:id]).first)

      flash[:danger] = t("dirmon_entry.find.failure", id: params[:id])
      redirect_to(dirmon_entries_path, status: :see_other)
    end

    def dirmon_params
      params.fetch(:rocket_job_dirmon_entry, {}).permit(:name, :archive_directory, :pattern, :job_class_name, :properties)
    end

    # The columns of the Dirmon entries list that its search box searches. A pattern can hold credentials, which the
    # list leaves out, see RocketJob::DirmonEntry#pattern_display_name, so it is only searched for a role that can edit
    # an entry, whose form shows the pattern as stored. Otherwise a search could find a password one letter at a time.
    def dirmon_search_columns
      can?(:edit, RocketJob::DirmonEntry) ? %i[job_class_name name pattern] : %i[job_class_name name]
    end

    def render_datatable(entries, description)
      respond_to do |format|
        format.html do
          @description = description
          render :index
        end

        format.json do
          query                 = RocketJobMissionControl::Query.new(entries, name: :asc)
          query.search_columns  = dirmon_search_columns
          query.display_columns = %w[name _type pattern]
          render(json: DirmonEntriesDatatable.new(view_context, query))
        end
      end
    end
  end
end
