module RocketJobMissionControl
  class JobsController < RocketJobMissionControl::ApplicationController
    before_action :find_job_or_redirect, except: %i[index aborted completed failed paused queued running scheduled]
    before_action :authorize_read, only: %i[index running paused completed aborted failed queued scheduled]
    before_action :show_sidebar

    rescue_from StandardError, with: :error_occurred
    # Declared after StandardError, so that it takes precedence. Named as a String, since Rocket Job only loads AASM
    # with its state machine classes, such as its jobs, which this controller can be loaded before.
    rescue_from "AASM::InvalidTransition", with: :action_not_allowed

    def index
      jobs            = RocketJob::Job.all.only(JobsDatatable::ALL_FIELDS)
      @data_table_url = jobs_url(format: "json")

      render_datatable(jobs, "All", JobsDatatable::ALL_COLUMNS, id: :desc)
    end

    def running
      # Prevent throttled jobs from displaying.
      jobs            = RocketJob::Job.
                        running.
                        where(:started_at.lte => (Time.now - 0.1)).
                        only(JobsDatatable::RUNNING_FIELDS)
      @data_table_url = running_jobs_url(format: "json")

      render_datatable(jobs, "Running", JobsDatatable::RUNNING_COLUMNS, priority: :asc, created_at: :asc)
    end

    def paused
      jobs            = RocketJob::Job.paused.only(JobsDatatable::COMMON_FIELDS)
      @data_table_url = paused_jobs_url(format: "json")

      render_datatable(jobs, "Paused", JobsDatatable::PAUSED_COLUMNS, completed_at: :desc)
    end

    def completed
      jobs            = RocketJob::Job.completed.only(JobsDatatable::COMMON_FIELDS)
      @data_table_url = completed_jobs_url(format: "json")

      render_datatable(jobs, "Completed", JobsDatatable::COMPLETED_COLUMNS, completed_at: :desc)
    end

    def aborted
      jobs            = RocketJob::Job.aborted.only(JobsDatatable::COMMON_FIELDS)
      @data_table_url = aborted_jobs_url(format: "json")

      render_datatable(jobs, "Aborted", JobsDatatable::ABORTED_COLUMNS, completed_at: :desc)
    end

    def failed
      jobs            = RocketJob::Job.failed.only(JobsDatatable::COMMON_FIELDS)
      @data_table_url = failed_jobs_url(format: "json")

      render_datatable(jobs, "Failed", JobsDatatable::FAILED_COLUMNS, completed_at: :desc)
    end

    def queued
      jobs            = RocketJob::Job.queued_now.only(JobsDatatable::QUEUED_FIELDS)
      @data_table_url = queued_jobs_url(format: "json")

      render_datatable(jobs, "Queued", JobsDatatable::QUEUED_COLUMNS, priority: :asc, created_at: :asc)
    end

    def scheduled
      jobs            = RocketJob::Job.scheduled.only(JobsDatatable::SCHEDULED_FIELDS)
      @data_table_url = scheduled_jobs_url(format: "json")

      render_datatable(jobs, "Scheduled", JobsDatatable::SCHEDULED_COLUMNS, run_at: :asc)
    end

    def show
      authorize! :read, @job
    end

    def edit
      authorize! :edit, @job
    end

    def update
      authorize! :update, @job
      permitted_params = JobSanitizer.sanitize(job_params, @job.class, @job)

      assign_job_values(@job, permitted_params)

      if @job.errors.empty? && @job.valid? && @job.save
        redirect_to job_path(@job)
      else
        render :edit, status: FORM_ERROR_STATUS
      end
    end

    def abort
      authorize! :abort, @job
      @job.abort!
      redirect_to(job_path(@job), status: :see_other)
    end

    def destroy
      authorize! :destroy, @job
      @job.destroy
      redirect_to(jobs_path, status: :see_other)
    end

    def retry
      authorize! :retry, @job
      @job.retry!
      redirect_to(job_path(@job), status: :see_other)
    end

    def pause
      authorize! :pause, @job
      @job.pause!
      redirect_to(job_path(@job), status: :see_other)
    end

    def resume
      authorize! :resume, @job
      @job.resume!
      redirect_to(job_path(@job), status: :see_other)
    end

    def run_now
      authorize! :run_now, @job
      @job.unset(:run_at) if @job.scheduled?
      redirect_to(job_path(@job), status: :see_other)
    end

    def fail
      authorize! :fail, @job
      @job.fail!

      redirect_to(job_path(@job), status: :see_other)
    end

    def view_slice
      # Params from RocketJob. Exceptions are grouped by class_name.
      # Scope: [[slice1], [slice2], [slice(n)]
      authorize! :view_slice, @job
      error_type = params[:error_type]
      scope      = failed_slices(error_type)

      # Used by pagination to display the correct slice
      # Offset refers to the slice number from the array "scope".
      @offset         = params.fetch(:offset, 0).to_i
      current_failure = scope.limit(1).skip(@offset).first
      return failed_slice_gone unless current_failure

      # Instance variables to share with the view and pagination.
      # The slice lists its records, and numbers them, see Sliced::Slice#to_a and #record_number_at.
      @slice                 = current_failure
      @lines                 = current_failure.to_a
      @failure_exception     = current_failure.exception
      @failure_record_number = current_failure.current_record_number
      @view_slice_pagination = {
        record_number: current_failure.processing_record_number,
        offset:        @offset,
        total:         (scope.count - 1)
      }
    end

    def edit_slice
      # We need all the instance varaibles from the view_slice (above) to able to
      # Build the form as an array but only display the bad line
      authorize! :edit_slice, @job
      error_type      = params[:error_type]
      @line_index     = params[:line_index].to_i
      current_failure = named_failed_slice(error_type)
      return failed_slice_gone unless current_failure

      # The slice lists its records, and numbers them, see #view_slice.
      @lines = current_failure.to_a
      return failed_record_gone(current_failure, error_type) unless shown_record_index?(current_failure, @line_index)
      return failed_record_changed(current_failure, error_type) unless shown_record?(@lines[@line_index])

      @slice             = current_failure
      @slice_path        = failed_slice_path(current_failure, error_type)
      @failure_exception = current_failure.exception
    end

    def update_slice
      authorize! :update_slice, @job

      # Params from the edit_slice form
      error_type = params[:error_type]
      line_index = params[:line_index].to_i

      slice = named_failed_slice(error_type)
      return failed_slice_gone unless slice

      # The slice replaces only the edited record, converted from its text back into
      # a record of the same kind, see RecordEditor, and keeps its other records, and
      # what they hold besides, such as the header row of the rows of a file.
      records = slice.to_a
      return failed_record_gone(slice, error_type) unless shown_record_index?(slice, line_index)
      return failed_record_changed(slice, error_type) unless shown_record?(records[line_index])

      record = RecordEditor.from_text(params.dig("job", "record"), records[line_index])
      begin
        slice.replace_record(line_index, record)
      rescue ArgumentError => e
        # The rows of a file only hold a row that their format reads, see
        # IOStreams::Slice, such as a Hash for the :hash format, not text.
        flash[:danger] = "Error updating record #{shown_record_number}: #{e.message}"
        return redirect_to(failed_slice_path(slice, error_type), status: :see_other)
      end

      # A slice has no validations, so it is saved, or raises.
      slice.save!
      logger.info("Slice Updated By #{login}, job: #{@job.id}, file_name: #{helpers.job_upload_file_name(@job)}")
      flash[:success] = "slice updated"
      redirect_to failed_slice_path(slice, error_type), status: :see_other
    rescue EncodingError, JSON::ParserError, BSON::Error => e
      # Mongo only stores UTF-8, so a record left with invalid bytes cannot be
      # saved, and the JSON of a record that is not text must be valid.
      # Surface it instead of returning a 500.
      flash[:danger] = "Error updating slice: #{e.message}"
      redirect_to (slice ? failed_slice_path(slice, error_type) : job_path(@job)), status: :see_other
    end

    def delete_line
      authorize! :edit_slice, @job

      # Params from the edit_slice form
      error_type = params[:error_type]
      line_index = params[:line_index].to_i

      slice = named_failed_slice(error_type)
      return failed_slice_gone unless slice

      # The slice deletes only the selected record, not every record equal to it,
      # and keeps what its records hold besides, see #update_slice.
      records = slice.to_a
      return failed_record_gone(slice, error_type) unless shown_record_index?(slice, line_index)
      return failed_record_changed(slice, error_type) unless shown_record?(records[line_index])

      record_number = slice.record_number_at(line_index)
      slice.delete_record(line_index)

      # A slice has no validations, so it is saved, or raises.
      slice.save!
      logger.info("Line Deleted By #{login}, job: #{@job.id}, file_name: #{helpers.job_upload_file_name(@job)}")
      flash[:success] = "Record #{record_number} removed from the slice."
      redirect_to failed_slice_path(slice, error_type), status: :see_other
    end

    def exception
      authorize! :read, @job
      error_type = params[:error_type]
      offset     = params.fetch(:offset, 0).to_i

      if error_type.blank?
        flash[:warning] = t("job.failures.no_errors")
        return redirect_to(job_path(@job))
      end

      scope = failed_slices(error_type)
      count = scope.count
      unless count.positive?
        flash[:warning] = t("job.failures.no_errors")
        return redirect_to(job_path(@job))
      end

      current_failure = scope.limit(1).skip(offset).first
      return failed_slice_gone unless current_failure

      @failure_exception     = current_failure.exception
      @failure_record_number = current_failure.current_record_number

      @pagination = {
        offset: offset,
        total:  (count - 1)
      }
    end

    private

    # Redirects to the job's page when its state does not allow the action, since the page that offered the action
    # was shown before the job changed state, such as Pause on a job that has since completed. Each action fires the
    # event of its own name. Any other event that is refused, such as one that a callback of the job fires on another
    # job, is an error.
    def action_not_allowed(exception)
      return error_occurred(exception) unless exception.object.equal?(@job) && exception.event_name.to_s == action_name

      flash[:warning] = t("job.action.not_allowed", action: exception.event_name, state: exception.originating_state)
      redirect_to(job_path(@job), status: :see_other)
    end

    # Redirects to the job's page when the failed slice that a page, link or form names is gone, such as after the
    # job was retried in another tab.
    def failed_slice_gone
      flash[:warning] = t("job.failures.slice_gone")
      redirect_to(job_path(@job), status: :see_other)
    end

    # Redirects to the failed slice when the record that a link or form names is no longer where its page showed it, see
    # #shown_record_index?, such as one deleted in another tab, or a row of a file after a row deleted there, or when the
    # link or form names no record number, such as one from a page shown before Mission Control 8.
    def failed_record_gone(slice, error_type)
      flash[:warning] =
        if shown_record_number
          t("job.failures.record_gone", record_number: shown_record_number)
        else
          t("job.failures.record_not_named")
        end
      redirect_to(failed_slice_path(slice, error_type), status: :see_other)
    end

    # Redirects to the failed slice when the record that a link or form names is not the one that its page showed, see
    # #shown_record?, such as one edited in another tab, or a record numbered by its place that took the place of one
    # deleted there.
    def failed_record_changed(slice, error_type)
      flash[:warning] = t("job.failures.record_changed", record_number: shown_record_number)
      redirect_to(failed_slice_path(slice, error_type), status: :see_other)
    end

    # Returns [Mongoid::Criteria] the job's failed slices with an exception of the supplied class, in the order of
    # their pages, see #view_slice: by id, which #failed_slice_path relies on.
    def failed_slices(error_type)
      @job.input.failed.where("exception.class_name" => error_type).order(_id: 1)
    end

    # Returns [String] the path of the page of the supplied failed slice, see #view_slice, at its place among the
    # failed slices with an exception of the supplied class now, which changes when a slice before it is no longer
    # failed: the number of those before it, in the order of #failed_slices.
    def failed_slice_path(slice, error_type)
      offset = failed_slices(error_type).where(:_id.lt => slice.id).count
      view_slice_job_path(@job, error_type: error_type, offset: offset)
    end

    # Returns [RocketJob::Sliced::Slice] the failed slice that a link or form names by its id, or nil when it is no
    # longer a failed slice with an exception of the supplied class, such as after the job was retried. A slice is
    # named by its id, rather than by its place among the failed slices, since that place changes when a slice before
    # it is no longer failed.
    def named_failed_slice(error_type)
      failed_slices(error_type).where(id: params[:slice_id].to_s).first
    end

    # Whether the supplied index, from a link or form, is that of a record of the supplied slice with the record number
    # that its page showed, see #shown_record_number. The rows of a file keep their record numbers, see
    # RocketJob::Sliced::Slice#record_number_at, so a row is at another index once a row before it is deleted.
    def shown_record_index?(slice, line_index)
      (0...slice.size).cover?(line_index) && slice.record_number_at(line_index) == shown_record_number
    end

    # Returns [Integer] the record number of the record that the page of a link or form showed, or nil when the link or
    # form names none, such as one from a page shown before Mission Control 8.
    def shown_record_number
      Integer(params[:record_number].to_s, 10, exception: false)
    end

    # Whether the supplied record is the one that the page of a link or form showed, by the digest of that record,
    # see RecordEditor.digest.
    def shown_record?(record)
      RecordEditor.digest(record) == params[:record_digest]
    end

    def assign_job_values(target, hash)
      hash.each_pair do |attribute, value|
        if attribute == :input_categories
          value.each do |category_hash|
            h = category_hash.dup
            assign_job_values(target.input_category(h.delete(:name)), h)
          end
        elsif attribute == :output_categories
          value.each do |category_hash|
            h = category_hash.dup
            assign_job_values(target.output_category(h.delete(:name)), h)
          end
        elsif attribute != :id
          target.send("#{attribute}=", value)
        end
      end
    end

    def authorize_read
      authorize! :read, RocketJob::Job
    end

    def show_sidebar
      @jobs_sidebar = true
    end

    def find_job_or_redirect
      return if (@job = RocketJob::Job.where(id: params[:id]).first)

      flash[:danger] = t("job.find.failure", id: params[:id])

      redirect_to(jobs_path, status: :see_other)
    end

    def job_params
      params.require(:job).permit(
        job_fields,
        input_categories_attributes:  %i[id name format schema encoding invalid_characters validate_rows slice_size],
        output_categories_attributes: %i[id name format schema encoding]
      )
    end

    def job_fields
      @job.class.user_editable_fields.collect do |field_name|
        field = @job.class.fields[field_name.to_s]
        field.type.name == "Array" ? {field_name.to_sym => []} : field_name.to_sym
      end
    end

    def error_occurred(exception)
      if defined?(SemanticLogger::Logger) && logger.is_a?(SemanticLogger::Logger)
        logger.error "Error loading a job", exception
      else
        logger.error "Error loading a job. #{exception.class}: #{exception.message}\n#{(exception.backtrace || []).join("\n")}"
      end

      flash[:danger] = if exception.is_a?(AccessGranted::AccessDenied)
                         "Access not authorized."
                       else
                         "Error loading jobs."
                       end

      raise exception if Rails.env.local?

      redirect_back_or_to(jobs_path, allow_other_host: false, status: :see_other)
    end

    def render_datatable(jobs, description, columns, sort_order)
      respond_to do |format|
        format.html do
          @description  = description
          @columns      = columns
          @table_layout = build_table_layout(columns)
          render :index
        end
        format.json do
          query                 = RocketJobMissionControl::Query.new(jobs, sort_order)
          query.search_columns  = %i[_type description]
          query.display_columns = columns.collect { |c| c[:field] }.compact
          render(json: JobsDatatable.new(view_context, query, columns))
        end
      end
    end

    def build_table_layout(columns)
      index = 0
      columns.collect do |column|
        h             = {data: index.to_s}
        h[:width]     = column[:width] if column.key?(:width)
        h[:orderable] = column[:orderable] if column.key?(:orderable)
        index += 1
        h
      end
    end
  end
end
