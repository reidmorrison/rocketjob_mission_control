require_relative "../../test_helper"
require_relative "../../compare_hashes"

module RocketJobMissionControl
  class JobsControllerTest < ActionController::TestCase
    class PausableJob < RocketJob::Job
      self.pausable = true

      def perform
        21
      end
    end

    # Aborts another job when it is aborted, as a job class of the host application could.
    class AbortsOtherJob < RocketJob::Job
      field :other_job_id, type: String

      after_abort :abort_other_job

      def perform
      end

      private

      def abort_other_job
        RocketJob::Job.find(other_job_id).abort!
      end
    end

    # A batch job whose main input category is read through a contract, see RocketJob::Batch::Contracts.
    class ContractJob < RocketJob::Job
      include RocketJob::Batch

      self.destroy_on_complete = false

      input_contract do
        field :id,     :integer, required: true
        field :amount, :number,  decimals: 2
      end

      # The id of each record that #perform received, so that a test can check which records a run read.
      def self.performed_ids
        @performed_ids ||= []
      end

      def perform(order)
        self.class.performed_ids << order.id
        order.id
      end
    end

    describe JobsController do
      before do
        set_role(:admin)
        RocketJob::Job.delete_all
      end

      let :job do
        RocketJob::Jobs::SimpleJob.create!
      end

      let :pausable_job do
        PausableJob.create!
      end

      let :failed_job do
        job = KaboomBatchJob.new
        job.input_category.slice_size = 1
        job.upload do |stream|
          stream << "first record"
          stream << "second record"
          stream << "third record"
        end
        job.save!

        # Run all 3 slices now to get exceptions for each.
        3.times do
          job.perform_now
        rescue ArgumentError, RuntimeError, EOFError
        end
        job
      end

      job_states = RocketJob::Job.aasm.states.collect(&:name)

      let :one_job_for_every_state do
        job_states.collect do |state|
          RocketJob::Jobs::SimpleJob.create!(state: state, worker_name: "worker", started_at: (Time.now - 0.5))
        end
      end

      %i[pause resume abort retry fail].each do |state|
        describe "PATCH ##{state}" do
          describe "with an invalid job id" do
            before do
              patch state, params: {id: 42, job: {id: 42, priority: 12}}
            end

            it "redirects" do
              assert_redirected_to jobs_path
            end

            it "adds a flash alert message" do
              assert_equal I18n.t("job.find.failure", id: 42), flash[:danger]
            end
          end

          describe "with a valid job id" do
            before do
              case state
              when :pause, :fail, :abort
                pausable_job.start!
              when :resume
                pausable_job.pause!
              when :retry
                pausable_job.fail!
              end
              params = {id: pausable_job.id, job: {id: pausable_job.id, priority: pausable_job.priority}}
              patch state, params: params
            end

            it "redirects to the job" do
              assert_redirected_to job_path(pausable_job.id)
            end

            it "transitions the job" do
              assert_not_equal state, pausable_job.state
            end
          end
        end
      end

      describe "PATCH #run_now" do
        let(:scheduled_job) { RocketJob::Jobs::SimpleJob.create!(run_at: 2.days.from_now) }

        before do
          patch :run_now, params: {id: scheduled_job.id}
        end

        it "redirects to the job path" do
          assert_redirected_to job_path(scheduled_job.id)
        end

        it "updates run_at" do
          assert_nil scheduled_job.reload.run_at
        end
      end

      describe "PATCH #update" do
        describe "with an invalid job id" do
          before do
            patch :update, params: {id: 42, job: {id: 42, priority: 12}}
          end

          it "redirects" do
            assert_redirected_to jobs_path
          end

          it "adds a flash alert message" do
            assert_equal I18n.t("job.find.failure", id: 42), flash[:danger]
          end
        end

        describe "with a valid job id" do
          before do
            params = {id: job.id, job: {id: job.id, priority: 12, blah: 23, description: "", log_level: "", state: "failed"}}
            patch :update, params: params
          end

          it "redirects to the job" do
            assert_redirected_to job_path(job.id)
          end

          it "updates the job correctly" do
            assert_equal 12, job.reload.priority
          end

          it "calls sanitize" do
            job.reload

            assert_nil job.description
            assert_nil job.log_level
            assert_equal :queued, job.state
          end
        end
      end

      describe "GET #show" do
        describe "with an invalid job id" do
          before do
            get :show, params: {id: 42}
          end

          it "redirects" do
            assert_redirected_to jobs_path
          end

          it "adds a flash alert message" do
            assert_equal I18n.t("job.find.failure", id: 42), flash[:danger]
          end
        end

        describe "with a valid job id" do
          before do
            get :show, params: {id: job.id}
          end

          it "succeeds" do
            assert_response :success
          end

          it "assigns the job" do
            assert_equal job.id, assigns(:job).id
          end
        end
      end

      describe "GET #exception" do
        describe "with an invalid job id" do
          before do
            get :exception, params: {id: 42}
          end

          it "redirects" do
            assert_redirected_to jobs_path
          end

          it "adds a flash alert message" do
            assert_equal I18n.t("job.find.failure", id: 42), flash[:danger]
          end
        end

        describe "with a valid job id" do
          describe "without an exception" do
            before do
              get :exception, params: {id: failed_job.id, error_type: "Blah"}
            end

            it "redirects to job path" do
              assert_redirected_to job_path(failed_job.id)
            end

            it "notifies the user" do
              assert_equal I18n.t("job.failures.no_errors"), flash[:warning]
            end
          end

          describe "without an error type" do
            before do
              get :exception, params: {id: failed_job.id}
            end

            it "redirects to job path" do
              assert_redirected_to job_path(failed_job.id)
            end

            it "notifies the user" do
              assert_equal I18n.t("job.failures.no_errors"), flash[:warning]
            end
          end

          it "redirects to the job when the slice is gone" do
            error_type = failed_job.input.failed.order(_id: 1).first.exception.class_name
            get :exception, params: {id: failed_job.id, error_type: error_type, offset: "99"}

            assert_redirected_to job_path(failed_job)
            assert_equal I18n.t("job.failures.slice_gone"), flash[:warning]
          end

          describe "with exception" do
            # Derive the error type from a real failed slice so the test does not
            # depend on which error class KaboomBatchJob raised for each slice.
            let(:failed_slice) { failed_job.input.failed.order(_id: 1).first }
            let(:error_type)   { failed_slice.exception.class_name }

            before do
              get :exception, params: {id: failed_job.id, error_type: error_type}
            end

            it "succeeds" do
              assert_response :success
            end

            it "assigns the job" do
              assert_equal failed_job.id, assigns(:job).id
            end

            it "paginates" do
              expected_total = failed_job.input.failed.where("exception.class_name" => error_type).count - 1

              assert_equal 0,              assigns(:pagination)[:offset], assigns(:pagination)
              assert_equal expected_total, assigns(:pagination)[:total],  assigns(:pagination)
            end

            it "returns the first exception" do
              assert_equal error_type, assigns(:failure_exception).class_name
              assert_equal failed_slice.exception.message, assigns(:failure_exception).message
              assert_predicate assigns(:failure_exception).backtrace, :present?
            end
          end
        end
      end

      ([:index] + job_states).each do |state|
        describe "GET ##{state}" do
          describe "html" do
            describe "with no #{state} servers" do
              before do
                get state
              end

              it "succeeds" do
                assert_response :success
              end

              it "renders template" do
                assert_template :index
              end
            end

            describe "with #{state} servers" do
              before do
                one_job_for_every_state
                get state
              end

              it "succeeds" do
                assert_response :success
              end

              it "renders template" do
                assert_template :index
              end
            end
          end

          describe "json" do
            describe "with no #{state} server" do
              before do
                get state, format: :json
              end

              it "succeeds" do
                assert_response :success
                json     = JSON.parse(response.body)
                expected = {
                  "data"            => [],
                  "draw"            => 0,
                  "recordsFiltered" => 0,
                  "recordsTotal"    => 0
                }

                assert_equal expected, json
              end
            end

            describe "with #{state} server" do
              before do
                set_role(:admin)
                one_job_for_every_state
                get state, format: :json
              end

              it "succeeds" do
                assert_response :success
                json          = JSON.parse(response.body)
                expected_data = {
                  aborted:   {
                    "0"           => /#{RocketJob::Jobs::SimpleJob.name}/,
                    "1"           => "",
                    "2"           => /UTC/,
                    "3"           => /ms/,
                    "4"           => %r{/jobs/#{RocketJob::Jobs::SimpleJob.aborted.first.id}},
                    "DT_RowClass" => "rjmc-card callout callout-aborted"
                  },
                  failed:    {
                    "0"           => /#{RocketJob::Jobs::SimpleJob.name}/,
                    "1"           => "",
                    "2"           => /UTC/,
                    "3"           => /ms/,
                    "4"           => %r{/jobs/#{RocketJob::Jobs::SimpleJob.failed.first.id}},
                    "DT_RowClass" => "rjmc-card callout callout-failed"
                  },
                  paused:    {
                    "0"           => /#{RocketJob::Jobs::SimpleJob.name}/,
                    "1"           => "",
                    "2"           => /UTC/,
                    "3"           => /ms/,
                    "4"           => %r{/jobs/#{RocketJob::Jobs::SimpleJob.paused.first.id}},
                    "DT_RowClass" => "rjmc-card callout callout-paused"
                  },
                  completed: {
                    "0"           => /#{RocketJob::Jobs::SimpleJob.name}/,
                    "1"           => "",
                    "2"           => /UTC/,
                    "3"           => /ms/,
                    "4"           => %r{/jobs/#{RocketJob::Jobs::SimpleJob.completed.first.id}},
                    "DT_RowClass" => "rjmc-card callout callout-completed"
                  },
                  running:   {
                    "0"           => /#{RocketJob::Jobs::SimpleJob.name}/,
                    "1"           => "",
                    "2"           => /UTC/,
                    "3"           => /ms/,
                    "4"           => %r{/jobs/#{RocketJob::Jobs::SimpleJob.running.first.id}},
                    "DT_RowClass" => "rjmc-card callout callout-running"
                  },
                  queued:    {
                    "0"           => /#{RocketJob::Jobs::SimpleJob.name}/,
                    "1"           => "",
                    "2"           => /0/,
                    "3"           => /ms/,
                    "4"           => %r{/jobs/#{RocketJob::Jobs::SimpleJob.queued.first.id}},
                    "DT_RowClass" => "rjmc-card callout callout-queued"
                  }
                }

                assert_equal 0, json["draw"]
                if state == :index
                  assert_equal 6, json["recordsTotal"]
                  assert_equal 6, json["recordsFiltered"]
                  compare_array_of_hashes(expected_data.values, json["data"])
                else
                  assert_equal 1, json["recordsTotal"]
                  assert_equal 1, json["recordsFiltered"]
                  # Columns change by state
                  # compare_hash expected_data[state], json['data'].first
                end
              end
            end
          end
        end
      end

      # Turbo sends an action link with its own verb, which fetch keeps across a 302, but not across a 303.
      describe "a redirect from an action link" do
        it "is a 303 for a job that is not found" do
          patch :pause, params: {id: 42}

          assert_response :see_other
          assert_redirected_to jobs_path
        end

        # The rescue only redirects outside of development and test.
        it "is a 303 for a role that may not act on the job" do
          set_role(:dirmon)
          Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new("production")) do
            patch :pause, params: {id: pausable_job.id}
          end

          assert_response :see_other
          assert_redirected_to jobs_path
          assert_equal "Access not authorized.", flash[:danger]
        end
      end

      # A page shown before the job changed state offers an action that the job no longer allows.
      describe "an action that the job's state does not allow" do
        {pause: :completed, resume: :running, abort: :completed, retry: :running, fail: :aborted}.each_pair do |action, state|
          it "says why for #{action} on a #{state} job" do
            stale_job = PausableJob.create!(state: state, started_at: Time.now)
            patch action, params: {id: stale_job.id}

            assert_response :see_other
            assert_redirected_to job_path(stale_job)
            assert_equal "Could not #{action} the job while it is #{state}.", flash[:warning]
            assert_equal state, stale_job.reload.state
          end
        end

        it "is an error when another job refuses an event that the job fires" do
          other_job        = RocketJob::Jobs::SimpleJob.create!(state: :completed)
          aborts_other_job = AbortsOtherJob.create!(other_job_id: other_job.id.to_s)

          error = assert_raises(AASM::InvalidTransition) { patch :abort, params: {id: aborts_other_job.id} }
          assert_equal other_job, error.object
        end

        it "says why for pause on a running job that cannot be paused" do
          job.start!
          patch :pause, params: {id: job.id}

          assert_response :see_other
          assert_redirected_to job_path(job)
          assert_equal "Could not pause the job while it is running.", flash[:warning]
          assert_equal :running, job.reload.state
        end
      end

      describe "role base authentication control" do
        %i[index aborted completed failed paused queued running scheduled].each do |method|
          it "#{method} has read access as default" do
            get method, format: :json

            assert_response :success
          end
        end

        %i[update abort retry pause resume run_now fail].each do |method|
          describe method.to_s do
            before do
              case method
              when :pause, :fail, :abort
                pausable_job.start!
              when :resume
                pausable_job.pause!
              when :retry, :exception
                pausable_job.fail!
              end

              @params = {id: pausable_job.id, job: {id: pausable_job.id, priority: pausable_job.priority}}
            end

            %i[admin editor operator manager].each do |role|
              it "redirects with #{method} method and role #{role}" do
                set_role(role)
                patch method, params: @params

                assert_response(:redirect)
              end
            end

            %i[dirmon user].each do |role|
              it "raises authentication error for #{role}" do
                set_role(role)
                assert_raises AccessGranted::AccessDenied do
                  patch method, params: @params
                end
              end
            end
          end
        end
      end

      # Derive the error type and slice from a real failed slice so the lookups
      # (which filter by error type) match the slice under test, regardless of
      # which error class KaboomBatchJob happened to raise for each slice.
      describe "#view_slice" do
        let(:failed_slice) { failed_job.input.failed.order(_id: 1).first }
        let(:error_type)   { failed_slice.exception.class_name }

        before do
          get :view_slice, params: {id: failed_job.id, error_type: error_type, offset: "0"}
        end

        it "succeeds" do
          assert_response :success
        end

        it "assigns the failed slice details" do
          assert_equal error_type,                          assigns(:failure_exception).class_name
          assert_equal failed_slice.current_record_number,  assigns(:failure_record_number)
          assert_equal failed_slice,                        assigns(:slice)
          assert_equal failed_slice.to_a,                   assigns(:lines)
        end

        it "paginates from the requested offset" do
          assert_equal 0, assigns(:view_slice_pagination)[:offset]
          assert_equal failed_slice.processing_record_number, assigns(:view_slice_pagination)[:record_number]
        end

        it "renders the exception title and section" do
          assert_includes response.body, failed_job.class.name
          assert_includes response.body, "Exception"
          assert_includes response.body, error_type
          assert_includes response.body, failed_slice.exception.message
        end

        it "renders the records section with each record and its number" do
          assert_includes response.body, "Records"
          assert_includes response.body, "Content"
          failed_slice.records.each_with_index do |record, index|
            assert_includes response.body, record
            assert_includes response.body, (failed_slice.first_record_number + index).to_s
          end
        end

        it "highlights the failed record" do
          assert_includes response.body, "records-failed"
        end

        it "names the slice and the record in the Edit link of each record" do
          digest = RecordEditor.digest(failed_slice.records.first)

          assert_select "a[href*='slice_id=#{failed_slice.id}'][href*='record_number=#{failed_slice.first_record_number}']" \
                        "[href*='record_digest=#{digest}']", "Edit"
        end

        it "redirects to the job when the slice is gone" do
          get :view_slice, params: {id: failed_job.id, error_type: error_type, offset: "99"}

          assert_redirected_to job_path(failed_job)
          assert_equal I18n.t("job.failures.slice_gone"), flash[:warning]
        end

        it "renders a slice that holds no records" do
          failed_slice.delete_record(0)
          failed_slice.save!
          get :view_slice, params: {id: failed_job.id, error_type: error_type, offset: "0"}

          assert_response :success
          assert_not_includes response.body, "records-failed"
          assert_includes response.body, "if (failed) failed.focus();"
        end

        it "renders a slice that failed after its last record" do
          job, slice                 = failed_csv_job_and_slice
          slice.processing_at_record = slice.record_number_at(slice.size - 1) + 1
          slice.save!
          get :view_slice, params: {id: job.id, error_type: slice.exception.class_name, offset: "0"}

          assert_response :success
          assert_select "td.records-line-number", count: 3
          assert_select ".records-failed", 0
        end

        it "numbers the rows of a file as the slice numbers them, also after a record before them is removed" do
          job, slice = failed_csv_job_and_slice
          slice.delete_record(0)
          slice.save!
          get :view_slice, params: {id: job.id, error_type: slice.exception.class_name, offset: "0"}

          assert_select "td.records-line-number", count: 2
          assert_equal(%w[2 3], css_select("td.records-line-number").map { |cell| cell.text.strip })
        end

        it "highlights unprintable bytes in a record" do
          failed_slice.records = ["null\x00byte"]
          failed_slice.save!
          get :view_slice, params: {id: failed_job.id, error_type: error_type, offset: "0"}

          assert_includes response.body, "record-escape"
          assert_includes response.body, "\\x00"
        end

        it "shows a record that is not text as Extended JSON" do
          failed_slice.records = [{"name" => "Jack", "count" => 1}]
          failed_slice.save!
          get :view_slice, params: {id: failed_job.id, error_type: error_type, offset: "0"}

          assert_includes response.body, "{&quot;name&quot;:&quot;Jack&quot;,&quot;count&quot;:1}"
        end
      end

      describe "#edit_slice" do
        let(:failed_slice) { failed_job.input.failed.order(_id: 1).first }
        let(:error_type)   { failed_slice.exception.class_name }

        # Gets the edit page of the supplied record of the failed slice, as the slice's page showed it, or the supplied
        # record and record number.
        def edit_record(line_index, shown_record = failed_slice.records[line_index],
                        record_number: failed_slice.record_number_at(line_index))
          get :edit_slice, params: {
            id:            failed_job.id,
            error_type:    error_type,
            slice_id:      failed_slice.id,
            line_index:    line_index.to_s,
            record_number: record_number.to_s,
            record_digest: RecordEditor.digest(shown_record)
          }
        end

        before do
          edit_record(0)
        end

        it "succeeds" do
          assert_response :success
        end

        it "assigns the slice details" do
          assert_equal error_type,        assigns(:failure_exception).class_name
          assert_equal failed_slice,      assigns(:slice)
          assert_equal failed_slice.to_a, assigns(:lines)
          assert_equal 0,                 assigns(:line_index)
        end

        it "renders the edit slice title and record header" do
          assert_includes response.body, "Edit Slice"
          assert_includes response.body, "Edit Record: #{failed_slice.first_record_number}"
        end

        it "renders an editable text area for the record" do
          assert_match(/<textarea[^>]*input_slices/, response.body)
        end

        it "shows unprintable bytes as escapes in the text area" do
          failed_slice.records = ["null\x00byte"]
          failed_slice.save!
          edit_record(0)

          assert_includes response.body, "null\\x00byte"
        end

        it "confirms deletion with the record number" do
          assert_includes response.body, "Record #{failed_slice.first_record_number} will be deleted from the slice."
        end

        it "names the slice and the record that it shows in its form, its Delete link and its Cancel link" do
          digest = RecordEditor.digest(failed_slice.records.first)

          number = failed_slice.first_record_number

          assert_select "form[action*='slice_id=#{failed_slice.id}'][action*='record_number=#{number}'][action*='record_digest=#{digest}']"
          assert_select "a[data-turbo-method='patch'][href*='slice_id=#{failed_slice.id}'][href*='record_number=#{number}']" \
                        "[href*='record_digest=#{digest}']"
          assert_select "a[href=?]", view_slice_job_path(failed_job, error_type: error_type, offset: 0), text: "Cancel"
        end

        it "redirects to the job when the slice is gone" do
          get :edit_slice, params: {id: failed_job.id, error_type: error_type, slice_id: BSON::ObjectId.new, line_index: "0"}

          assert_redirected_to job_path(failed_job)
          assert_equal I18n.t("job.failures.slice_gone"), flash[:warning]
        end

        it "redirects to the slice when it no longer holds the record" do
          edit_record(1)

          assert_redirected_to view_slice_job_path(failed_job, error_type: error_type, offset: 0)
          assert_equal I18n.t("job.failures.record_gone", record_number: failed_slice.first_record_number + 1), flash[:warning]
        end

        it "redirects to the slice when a row of a file before its record was deleted in another tab, also when the row " \
           "now at its index equals it" do
          job, slice = failed_csv_job_and_slice(%w[first same same])
          # The page showed rows 1 to 3, and another tab has since deleted row 1, so row 3 is at the index of row 2.
          slice.delete_record(0)
          slice.save!
          get :edit_slice, params: {
            id:            job.id,
            error_type:    slice.exception.class_name,
            slice_id:      slice.id,
            line_index:    "1",
            record_number: "2",
            record_digest: RecordEditor.digest("same")
          }

          assert_response :see_other
          assert_redirected_to view_slice_job_path(job, error_type: slice.exception.class_name, offset: 0)
          assert_equal I18n.t("job.failures.record_gone", record_number: 2), flash[:warning]
        end

        it "redirects to the slice when the slice's page named no record number" do
          edit_record(0, record_number: nil)

          assert_response :see_other
          assert_redirected_to view_slice_job_path(failed_job, error_type: error_type, offset: 0)
          assert_equal I18n.t("job.failures.record_not_named"), flash[:warning]
        end

        it "redirects to the slice when its record is not the one that the slice's page showed" do
          edit_record(0, "another record")

          assert_response :see_other
          assert_redirected_to view_slice_job_path(failed_job, error_type: error_type, offset: 0)
          assert_equal I18n.t("job.failures.record_changed", record_number: failed_slice.first_record_number), flash[:warning]
        end

        it "shows a record that is not text as Extended JSON" do
          failed_slice.records = [{"name" => "Jack", "count" => 1}]
          failed_slice.save!
          edit_record(0)

          assert_includes response.body, "&quot;count&quot;: 1"
          assert_includes response.body, "This record is not text"
        end
      end

      describe "#update slice" do
        # Derive the error type from an actual failed slice so the lookup (which
        # filters by error type) matches the slice that was edited.
        let(:first_failed_slice) { failed_job.input.failed.order(_id: 1).first }
        let(:error_type)         { first_failed_slice.exception.class_name }

        before do
          params = {
            "job"           => {"record" => "1"},
            "error_type"    => error_type,
            "slice_id"      => first_failed_slice.id.to_s,
            "line_index"    => "0",
            "record_number" => first_failed_slice.record_number_at(0).to_s,
            "record_digest" => RecordEditor.digest(first_failed_slice.records.first),
            "id"            => failed_job.id.to_s
          }
          post :update_slice, params: params
        end

        # Replaces the records of the first failed slice, and returns it.
        def failed_slice_with(records)
          slice         = failed_job.input.failed.order(_id: 1).first
          slice.records = records
          slice.save!
          slice
        end

        # Posts the edit_slice form of the supplied record of the slice, as its page showed it, or the supplied record
        # and record number.
        def update_record(slice, line_index, text, shown_record = slice.records[line_index],
                          record_number: slice.record_number_at(line_index), job: failed_job)
          post :update_slice, params: {
            "job"           => {"record" => text},
            "error_type"    => slice.exception.class_name,
            "slice_id"      => slice.id.to_s,
            "line_index"    => line_index.to_s,
            "record_number" => record_number.to_s,
            "record_digest" => RecordEditor.digest(shown_record),
            "id"            => job.id.to_s
          }
          slice.reload
        end

        it "replaces only the edited record, keeping the type of each record" do
          slice = failed_slice_with([{"name" => "Jack", "count" => 1}, ["Jill", 2]])
          update_record(slice, 1, "[\"Jill\", 3]")

          assert_equal [{"name" => "Jack", "count" => 1}, ["Jill", 3]], slice.records
        end

        it "keeps the types of the values in a record edited as Extended JSON" do
          at    = Time.at(1_760_000_000).utc
          slice = failed_slice_with([{"name" => "Jack", "at" => at}])
          update_record(slice, 0, RecordEditor.to_text({"name" => "Jill", "at" => at}))

          assert_equal [{"name" => "Jill", "at" => at}], slice.records
        end

        it "keeps the header row of the rows of a file that the slice holds" do
          rows  = IOStreams::Slice.new(["Jack,21", "Jill,x"], header: %w[name age], format: :csv, record_number: 1)
          slice = failed_slice_with(rows)
          update_record(slice, 1, "Jill,22")

          assert_equal ["Jack,21", "Jill,22"], slice.records.rows
          assert_equal %w[name age], slice.records.header
        end

        it "reports a record that the rows of a file do not hold instead of raising" do
          slice = failed_slice_with(IOStreams::Slice.new([{"name" => "Jack"}], format: :hash, record_number: 1))
          update_record(slice, 0, %("abc"))

          assert_response :see_other
          assert_redirected_to view_slice_job_path(failed_job, error_type: slice.exception.class_name, offset: 0)
          assert_includes flash[:danger], "Error updating record 1:"
          assert_equal [{"name" => "Jack"}], failed_job.input.find(slice.id).records.rows
        end

        it "leaves a row of a file as it is when a row before it was deleted in another tab, also when the row now at " \
           "its index equals it" do
          job, slice = failed_csv_job_and_slice(%w[first same same])
          # The page showed rows 1 to 3, and another tab has since deleted row 1, so row 3 is at the index of row 2.
          slice.delete_record(0)
          slice.save!
          update_record(slice, 1, "changed", "same", record_number: 2, job: job)

          assert_response :see_other
          assert_equal I18n.t("job.failures.record_gone", record_number: 2), flash[:warning]
          assert_equal %w[same same], slice.to_a
          assert_equal [2, 3], [slice.record_number_at(0), slice.record_number_at(1)]
        end

        it "leaves the slice as it is when the page named no record number" do
          slice = failed_slice_with(["only"])
          update_record(slice, 0, "changed", record_number: nil)

          assert_response :see_other
          assert_redirected_to view_slice_job_path(failed_job, error_type: slice.exception.class_name, offset: 0)
          assert_equal I18n.t("job.failures.record_not_named"), flash[:warning]
          assert_equal ["only"], slice.records
        end

        it "reports JSON that is not valid instead of raising" do
          slice = failed_slice_with([{"name" => "Jack"}])
          update_record(slice, 0, "{oops")

          assert_response :see_other
          assert_redirected_to view_slice_job_path(failed_job, error_type: slice.exception.class_name, offset: 0)
          assert_predicate flash[:danger], :present?
          assert_equal [{"name" => "Jack"}], slice.records
        end

        it "redirects back to the same slice" do
          assert_redirected_to view_slice_job_path(failed_job, error_type: error_type, offset: 0)
        end

        it "adds a flash success message" do
          assert_equal "slice updated", flash[:success]
        end

        it "redirects to the job when the slice is gone" do
          post :update_slice, params: {
            "job"        => {"record" => "1"},
            "error_type" => error_type,
            "slice_id"   => BSON::ObjectId.new.to_s,
            "line_index" => "0",
            "id"         => failed_job.id.to_s
          }

          assert_response :see_other
          assert_redirected_to job_path(failed_job)
          assert_equal I18n.t("job.failures.slice_gone"), flash[:warning]
        end

        it "leaves the slice as it is when it no longer holds the record" do
          slice = failed_slice_with(["only"])
          update_record(slice, 1, "added")

          assert_response :see_other
          assert_redirected_to view_slice_job_path(failed_job, error_type: slice.exception.class_name, offset: 0)
          assert_equal I18n.t("job.failures.record_gone", record_number: slice.first_record_number + 1), flash[:warning]
          assert_equal ["only"], slice.records
        end

        it "leaves the slice as it is when the record is not the one that its page showed" do
          slice = failed_slice_with(%w[edited])
          update_record(slice, 0, "mine", "shown")

          assert_response :see_other
          assert_redirected_to view_slice_job_path(failed_job, error_type: slice.exception.class_name, offset: 0)
          assert_equal I18n.t("job.failures.record_changed", record_number: slice.first_record_number), flash[:warning]
          assert_equal %w[edited], slice.records
        end

        it "unescapes submitted records back to their original bytes" do
          slice = failed_job.input.failed.order(_id: 1).first
          update_record(slice, 0, "null\\x00byte")

          assert_equal "null\x00byte", slice.records.first
        end

        it "reports an error instead of raising when a record cannot be stored" do
          slice = failed_job.input.failed.order(_id: 1).first
          # \xA3 unescapes to an invalid UTF-8 byte, which Mongo cannot store.
          update_record(slice, 0, "bad\\xA3byte")

          assert_response :see_other
          assert_redirected_to view_slice_job_path(failed_job, error_type: slice.exception.class_name, offset: 0)
          assert_predicate flash[:danger], :present?
        end
      end

      describe "GET #edit" do
        describe "with a valid job id" do
          before do
            get :edit, params: {id: job.id}
          end

          it "succeeds" do
            assert_response :success
          end

          it "assigns the job" do
            assert_equal job.id, assigns(:job).id
          end
        end

        describe "with an invalid job id" do
          before do
            get :edit, params: {id: 42}
          end

          it "redirects" do
            assert_redirected_to jobs_path
          end
        end
      end

      describe "DELETE #destroy" do
        describe "with a valid job id" do
          before do
            job
            delete :destroy, params: {id: job.id}
          end

          it "redirects to the jobs list" do
            assert_redirected_to jobs_path
          end

          it "removes the job" do
            assert_nil RocketJob::Job.where(id: job.id).first
          end
        end

        describe "with an invalid job id" do
          before do
            delete :destroy, params: {id: 42}
          end

          it "redirects" do
            assert_redirected_to jobs_path
          end
        end
      end

      describe "PATCH #update with an invalid value" do
        before do
          # priority must be within 1..100, so this fails validation and the
          # controller re-renders the edit form instead of redirecting.
          patch :update, params: {id: job.id, job: {id: job.id, priority: 500}}
        end

        it "re-renders the edit form" do
          assert_response :unprocessable_content
          assert_template :edit
        end

        it "does not persist the invalid value" do
          assert_equal 50, job.reload.priority
        end

        it "says why in an alert" do
          assert_select "div.alert-danger", /Failed to save the changes!/
        end
      end

      describe "PATCH #delete_line" do
        let(:first_failed_slice) { failed_job.input.failed.order(_id: 1).first }
        let(:error_type)         { first_failed_slice.exception.class_name }

        before do
          patch :delete_line, params: {
            id:            failed_job.id,
            error_type:    error_type,
            slice_id:      first_failed_slice.id,
            line_index:    "0",
            record_number: first_failed_slice.record_number_at(0).to_s,
            record_digest: RecordEditor.digest(first_failed_slice.records.first)
          }
        end

        it "redirects to the slice view" do
          assert_redirected_to view_slice_job_path(failed_job, error_type: error_type, offset: 0)
        end

        it "adds a flash success message" do
          assert_match(/removed from the slice/, flash[:success])
        end

        it "redirects to the job when the slice is gone" do
          patch :delete_line, params: {id: failed_job.id, error_type: error_type, slice_id: BSON::ObjectId.new, line_index: "0"}

          assert_response :see_other
          assert_redirected_to job_path(failed_job)
          assert_equal I18n.t("job.failures.slice_gone"), flash[:warning]
        end
      end

      describe "a category's schema" do
        let(:schema) { {"fields" => [{"name" => "name"}, {"name" => "age", "type" => "integer"}]} }

        let :csv_job do
          job                       = CSVJob.new
          job.input_category.schema = schema
          job.save!
          job
        end

        def update_schema(text)
          patch :update, params: {
            id:  csv_job.id,
            job: {input_categories_attributes: {"0" => {name: "main", schema: text}}}
          }
          csv_job.reload
        end

        it "is shown on the job page" do
          get :show, params: {id: csv_job.id}

          assert_includes response.body, "Schema:"
          assert_includes response.body, "&quot;age&quot;"
        end

        it "is shown as the path or url of its file, without its password" do
          csv_job.input_category.schema = "sftp://user:secret@host/schemas/people.json"
          csv_job.save!
          get :show, params: {id: csv_job.id}

          assert_includes response.body, "sftp://host/schemas/people.json"
          assert_not_includes response.body, "secret"
        end

        it "can be edited as JSON" do
          get :edit, params: {id: csv_job.id}

          assert_match(/<textarea[^>]*name="job\[input_categories_attributes\]\[0\]\[schema\]"/, response.body)
          assert_includes response.body, "&quot;type&quot;: &quot;integer&quot;"
        end

        it "is saved from its JSON" do
          update_schema(JSON.generate("fields" => [{"name" => "name"}]))

          assert_equal({"fields" => [{"name" => "name"}]}, csv_job.input_category.schema)
        end

        it "is saved as the path or url of its file" do
          update_schema("s3://bucket/schemas/people.json")

          assert_equal "s3://bucket/schemas/people.json", csv_job.input_category.schema
        end

        it "is cleared when it is left blank" do
          update_schema("")

          assert_nil csv_job.input_category.schema
        end

        it "is not saved when its JSON is not valid" do
          update_schema("{ bad json")

          assert_template :edit
          assert_includes response.body, "Schema is not valid JSON"
          assert_equal schema, csv_job.input_category.schema
        end

        it "is not saved when it is not a valid schema" do
          update_schema(JSON.generate("fields" => [{"name" => "name", "type" => "timestamp"}]))

          assert_template :edit
          assert_equal schema, csv_job.input_category.schema
        end

        it "shows why it is not valid in its category" do
          update_schema(JSON.generate("fields" => [{"name" => "name", "type" => "timestamp"}]))

          assert_response :unprocessable_content
          assert_select ".card-body .alert-danger", /Schema is not valid/
        end
      end

      describe "a category's encoding" do
        let :csv_job do
          job                                   = CSVJob.new
          job.input_category.encoding           = "Windows-1252"
          job.input_category.invalid_characters = :raise
          job.save!
          job
        end

        it "is shown on the job page" do
          get :show, params: {id: csv_job.id}

          assert_includes response.body, "Encoding:"
          assert_includes response.body, "Windows-1252"
          assert_includes response.body, "Invalid Characters:"
        end

        [nil, ""].each do |encoding|
          it "is not shown on the job page when it is #{encoding.inspect}" do
            job                         = CSVJob.new
            job.input_category.encoding = encoding
            job.save!
            get :show, params: {id: job.id}

            assert_response :success
            assert_not_includes response.body, "Encoding:"
          end
        end

        it "can be edited" do
          get :edit, params: {id: csv_job.id}

          assert_match(/<select[^>]*name="job\[input_categories_attributes\]\[0\]\[encoding\]"/, response.body)
          assert_includes response.body, '<option selected="selected" value="Windows-1252">'
          assert_match(/input_categories_attributes\]\[0\]\[invalid_characters\]/, response.body)
        end

        it "is saved" do
          patch :update, params: {
            id:  csv_job.id,
            job: {input_categories_attributes: {"0" => {name: "main", encoding: "ISO-8859-1", invalid_characters: "replace"}}}
          }
          csv_job.reload

          assert_equal "ISO-8859-1", csv_job.input_category.encoding
          assert_equal :replace, csv_job.input_category.invalid_characters
        end

        it "is cleared when it is left blank" do
          patch :update, params: {
            id:  csv_job.id,
            job: {input_categories_attributes: {"0" => {name: "main", encoding: "", invalid_characters: ""}}}
          }
          csv_job.reload

          assert_nil csv_job.input_category.encoding
          assert_nil csv_job.input_category.invalid_characters
        end

        describe "that is not valid" do
          before do
            patch :update, params: {
              id:  csv_job.id,
              job: {input_categories_attributes: {"0" => {name: "main", encoding: "UTF-16"}}}
            }
          end

          it "is not saved" do
            assert_template :edit
            assert_equal "Windows-1252", csv_job.reload.input_category.encoding
          end

          it "shows why in the category" do
            assert_includes response.body, "writes a byte order mark in front of each piece of text, " \
                                           "so name its byte order, such as UTF-16LE"
          end
        end

        describe "of the output" do
          it "is shown on the job page" do
            job                          = DataImportJob.new
            job.output_category.encoding = "ISO-8859-1"
            job.save!
            get :show, params: {id: job.id}

            assert_includes response.body, "Encoding:"
            assert_includes response.body, "ISO-8859-1"
          end

          it "is not shown on the job page when it is blank" do
            job                          = DataImportJob.new
            job.output_category.encoding = ""
            job.save!
            get :show, params: {id: job.id}

            assert_response :success
            assert_not_includes response.body, "Encoding:"
          end
        end
      end

      describe "a category's validate_rows" do
        let :csv_job do
          job = CSVJob.new
          job.save!
          job
        end

        def update_validate_rows(value)
          patch :update, params: {
            id:  csv_job.id,
            job: {input_categories_attributes: {"0" => {name: "main", validate_rows: value}}}
          }
          csv_job.reload
        end

        it "is shown on the job page when the upload validates the rows" do
          get :show, params: {id: csv_job.id}

          assert_not_includes response.body, "Validate Rows:"

          csv_job.input_category.validate_rows = true
          csv_job.save!
          get :show, params: {id: csv_job.id}

          assert_includes response.body, "Validate Rows:"
          assert_not_includes response.body, "Mode:"
        end

        it "can be edited" do
          csv_job.input_category.validate_rows = false
          csv_job.save!
          get :edit, params: {id: csv_job.id}

          assert_select "select[name='job[input_categories_attributes][0][validate_rows]'] option[selected][value='false']"
          assert_select "select[name='job[input_categories_attributes][0][mode]']", 0
        end

        it "is shown as true for a category that Rocket Job 7 saved in the :hash mode" do
          csv_job.input_category.schema = {"fields" => [{"name" => "name"}]}
          csv_job.save!
          # Rocket Job 8 no longer has the mode, and reads a saved :hash mode as validate_rows: true.
          RocketJob::Job.collection.update_one({_id: csv_job.id}, {"$set" => {"input_categories.0.mode" => "hash"}})
          get :edit, params: {id: csv_job.id}

          assert_select "select[name='job[input_categories_attributes][0][validate_rows]'] option[selected][value='true']"
        end

        it "is saved" do
          update_validate_rows("true")

          assert csv_job.input_category.validate_rows
        end

        it "is cleared when it is left blank" do
          update_validate_rows("true")
          update_validate_rows("")

          assert_nil csv_job.input_category.validate_rows
        end
      end

      # Returns a job and its failed slice of the rows of a CSV file with the supplied records.
      def failed_csv_job_and_slice(names = %w[first second third])
        job = KaboomBatchJob.new
        job.input_category.format     = :csv
        job.input_category.slice_size = 3
        job.upload do |stream|
          stream << "name"
          names.each { |name| stream << name }
        end
        job.save!
        begin
          job.perform_now
        rescue ArgumentError
          # KaboomBatchJob fails each record, which fails its slice.
        end
        [job, job.input.failed.first]
      end

      # Deletes the record of the supplied slice at the supplied index, as a page that showed the supplied record names it,
      # with the record number that the slice gives it, or the supplied one.
      def delete_record(slice, line_index, shown_record, record_number: slice.record_number_at(line_index), job: failed_job)
        patch :delete_line, params: {
          id:            job.id,
          error_type:    slice.exception.class_name,
          slice_id:      slice.id,
          line_index:    line_index.to_s,
          record_number: record_number.to_s,
          record_digest: RecordEditor.digest(shown_record)
        }
      end

      describe "PATCH #delete_line of a record that the slice no longer holds" do
        it "leaves the slice as it is" do
          slice         = failed_job.input.failed.order(_id: 1).first
          slice.records = %w[only]
          slice.save!
          error_type = slice.exception.class_name
          delete_record(slice, 1, "gone")

          assert_response :see_other
          assert_redirected_to view_slice_job_path(failed_job, error_type: error_type, offset: 0)
          assert_equal I18n.t("job.failures.record_gone", record_number: slice.first_record_number + 1), flash[:warning]
          assert_equal %w[only], failed_job.input.find(slice.id).records
        end
      end

      describe "PATCH #delete_line from a page that named no record number" do
        it "leaves the slice as it is" do
          slice         = failed_job.input.failed.order(_id: 1).first
          slice.records = %w[only]
          slice.save!
          delete_record(slice, 0, "only", record_number: nil)

          assert_response :see_other
          assert_equal I18n.t("job.failures.record_not_named"), flash[:warning]
          assert_equal %w[only], failed_job.input.find(slice.id).records
        end
      end

      describe "PATCH #delete_line of a record that another record equals" do
        it "removes only the selected record" do
          slice         = failed_job.input.failed.order(_id: 1).first
          slice.records = %w[same same other]
          slice.save!
          delete_record(slice, 1, "same")

          assert_equal %w[same other], failed_job.input.find(slice.id).records
        end

        it "keeps the header row of the rows of a file that the slice holds" do
          slice         = failed_job.input.failed.order(_id: 1).first
          slice.records = IOStreams::Slice.new(["Jack,21", "Jill,x"], header: %w[name age], format: :csv, record_number: 1)
          slice.save!
          delete_record(slice, 1, "Jill,x")
          records = failed_job.input.find(slice.id).records

          assert_equal ["Jack,21"], records.rows
          assert_equal %w[name age], records.header
        end
      end

      describe "PATCH #delete_line of a record that took the place of the one that its page showed" do
        it "leaves the slice as it is" do
          slice         = failed_job.input.failed.order(_id: 1).first
          slice.records = %w[second third]
          slice.save!
          # The page showed %w[first second third], and another tab has since deleted "first".
          delete_record(slice, 1, "second")

          assert_response :see_other
          assert_equal I18n.t("job.failures.record_changed", record_number: slice.first_record_number + 1), flash[:warning]
          assert_equal %w[second third], failed_job.input.find(slice.id).records
        end
      end

      describe "PATCH #delete_line of a row of a file after a row deleted in another tab" do
        it "leaves the slice as it is, also when the row now at its index equals it" do
          job, slice = failed_csv_job_and_slice(%w[first same same])
          # The page showed rows 1 to 3, and another tab has since deleted row 1, so row 3 is at the index of row 2.
          slice.delete_record(0)
          slice.save!
          delete_record(slice, 1, "same", record_number: 2, job: job)
          slice = job.input.find(slice.id)

          assert_response :see_other
          assert_equal I18n.t("job.failures.record_gone", record_number: 2), flash[:warning]
          assert_equal [2, 3], [slice.record_number_at(0), slice.record_number_at(1)]
        end
      end

      describe "PATCH #delete_line of a record before the failed record" do
        it "keeps the slice on the failed record" do
          job, slice                 = failed_csv_job_and_slice
          slice.processing_at_record = slice.record_number_at(2)
          slice.save!
          delete_record(slice, 0, "first", job: job)
          slice = job.input.find(slice.id)

          assert_equal "third", slice.failed_record
          assert_equal 2, slice.processing_record_number
        end
      end

      describe "PATCH #delete_line of a slice whose place among the failed slices changed" do
        it "deletes the record from the slice that its page showed, and returns to that slice's page" do
          # Each slice fails with the same exception, so that they are all on the pages of one exception class.
          first_slice, middle_slice, shown_slice = failed_job.input.failed.order(_id: 1).to_a
          [first_slice, middle_slice].each { |slice| slice.set("exception.class_name" => shown_slice.exception.class_name) }
          shown_slice.records = %w[keep delete]
          shown_slice.save!
          # The page showed the third failed slice, and the first is no longer failed, such as after it was retried.
          first_slice.destroy
          delete_record(shown_slice, 1, "delete")

          assert_redirected_to view_slice_job_path(failed_job, error_type: shown_slice.exception.class_name, offset: 1)
          assert_equal %w[keep], failed_job.input.find(shown_slice.id).records
          assert_equal middle_slice.records, failed_job.input.find(middle_slice.id).records
        end
      end

      describe "a job with an input contract" do
        # The schema of a file without the field "id", which the contract requires.
        let(:schema_without_id) { {"fields" => [{"name" => "amount"}]} }

        # Runs the supplied job until it fails, or completes: the first run fails its slice on the record that the
        # contract cannot read, and the next fails the job, since none of its slices is still queued.
        def run_job(job)
          2.times do
            job.perform_now
          rescue IOStreams::Errors::InvalidValue
            # The contract cannot read a record, which fails its slice.
          end
          job.reload
        end

        # Retries the supplied failed job and runs it, and returns the id of each record that #perform received.
        def retry_job(job)
          ContractJob.performed_ids.clear
          job.retry!
          run_job(job)
          ContractJob.performed_ids.dup
        end

        describe "PATCH #update with a schema that does not meet the contract" do
          let(:contract_job) { ContractJob.create! }

          before do
            patch :update, params: {
              id:  contract_job.id,
              job: {input_categories_attributes: {"0" => {name: "main", schema: JSON.generate(schema_without_id)}}}
            }
          end

          it "is not saved" do
            assert_response :unprocessable_content
            assert_template :edit
            assert_nil contract_job.reload.input_category.schema
          end

          it "says why" do
            assert_select "div.alert-danger div.message",
                          /\AInput categories is not valid: main: The schema of the file does not meet the contract: it has no field for the field "id"/
          end
        end

        it "saves another field when the saved schema no longer meets the contract, as the form posts it" do
          # Saved before a deploy changed the contract.
          contract_job                       = ContractJob.new
          contract_job.input_category.schema = schema_without_id
          contract_job.save!(validate: false)
          patch :update, params: {
            id:  contract_job.id,
            job: {
              priority:                    "20",
              input_categories_attributes: {"0" => {name: "main", schema: JSON.pretty_generate(schema_without_id)}}
            }
          }

          assert_redirected_to job_path(contract_job)
          assert_equal 20, contract_job.reload.priority
          assert_equal schema_without_id, contract_job.input_category.schema
        end

        describe "a failed slice" do
          # A file whose third record holds an id that the contract cannot read as an integer, after a blank row, which
          # the contract skips, but counts as a record.
          let :contract_job do
            job = ContractJob.new
            job.upload(StringIO.new("id,amount\n1,10.00\n\nx,20\n4,30\n"), file_name: "orders.csv")
            job.save!
            run_job(job)
          end

          let(:failed_slice) { contract_job.input.failed.first }
          let(:error_type)   { failed_slice.exception.class_name }

          # The params that a link or form of the slice's page names the record at the supplied index with.
          def record_params(line_index, slice = failed_slice, job = contract_job)
            {
              id:            job.id,
              error_type:    slice.exception.class_name,
              slice_id:      slice.id,
              line_index:    line_index.to_s,
              record_number: slice.record_number_at(line_index).to_s,
              record_digest: RecordEditor.digest(slice.to_a[line_index])
            }
          end

          describe "#view_slice" do
            before do
              get :view_slice, params: {id: contract_job.id, error_type: error_type, offset: "0"}
            end

            it "says why the contract could not read the record" do
              assert_response :success
              assert_equal "IOStreams::Errors::InvalidValue", error_type
              assert_includes response.body, "is not a valid integer, in record 3 on line 4"
            end

            it "lists every row of the file, also the blank row, numbered as the slice numbers them" do
              assert_equal(%w[1 2 3 4], css_select("td.records-line-number").map { |cell| cell.text.strip })
              assert_equal(["1,10.00", "", "x,20", "4,30"], css_select("td code").map(&:text))
            end

            it "highlights the record that the contract could not read" do
              assert_select "tr.records-failed td.records-line-number", "3"
              assert_select "tr.records-failed code", "x,20"
            end
          end

          it "edits the record that the contract could not read" do
            get :edit_slice, params: record_params(2)

            assert_response :success
            assert_includes response.body, "Edit Record: 3"
            assert_select "textarea.input_slices", "x,20"
          end

          it "replaces the record, which the contract reads once the job is retried" do
            patch :update_slice, params: record_params(2).merge(job: {record: "3,20"})
            slice = contract_job.input.find(failed_slice.id)

            assert_redirected_to view_slice_job_path(contract_job, error_type: error_type, offset: 0)
            assert_equal ["1,10.00", "", "3,20", "4,30"], slice.to_a
            assert_equal([1, 2, 3, 4], (0...slice.size).map { |index| slice.record_number_at(index) })
            # The retry starts from the corrected record, and does not read the records before it again.
            assert_equal [3, 4], retry_job(contract_job)
            assert_predicate contract_job, :completed?
          end

          it "deletes the record, and the job processes the records after it once it is retried" do
            patch :delete_line, params: record_params(2)
            slice = contract_job.input.find(failed_slice.id)

            assert_redirected_to view_slice_job_path(contract_job, error_type: error_type, offset: 0)
            assert_equal ["1,10.00", "", "4,30"], slice.to_a
            assert_equal "4,30", slice.failed_record
            assert_equal [4], retry_job(contract_job)
            assert_predicate contract_job, :completed?
          end

          it "replaces a record of upload_slice, which the contract reads once the job is retried" do
            job = ContractJob.new
            job.upload_slice([{"id" => "1", "amount" => "10.00"}, {"id" => "x"}])
            job.save!
            run_job(job)
            slice = job.input.failed.first
            patch :update_slice, params: record_params(1, slice, job).merge(job: {record: '{"id": 2}'})

            assert_equal [{"id" => "1", "amount" => "10.00"}, {"id" => 2}], job.input.find(slice.id).to_a
            assert_equal [2], retry_job(job)
            assert_predicate job, :completed?
          end
        end
      end
    end

    def set_role(r)
      Config.authorization_callback = lambda {
        {roles: [r]}
      }
    end
  end
end
