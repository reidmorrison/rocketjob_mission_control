require_relative "../../test_helper"

module RocketJobMissionControl
  JobsHelper.include(RocketJobMissionControl::ApplicationHelper)

  class JobsHelperTest < ActionView::TestCase
    # A job class with a Time and a Date field of its own.
    class TimeFieldsJob < RocketJob::Job
      field :reported_at, type: Time
      field :due_on, type: Date

      def perform
      end
    end

    describe JobsHelper do
      describe "#jobs_icon" do
        let :job do
          RocketJob::Jobs::SimpleJob.new
        end

        it "shows queued" do
          assert_equal "fa-solid fa-inbox queued", job_icon(job)
        end

        it "shows running" do
          job.start
          job.worker_name = "test_worker"

          assert_equal "fa-solid fa-person-running running", job_icon(job)
        end

        it "shows sleeping" do
          job.start

          assert_equal "fa-solid fa-hourglass sleeping", job_icon(job)
        end

        it "shows failed" do
          job.start
          job.fail

          assert_equal "fa-solid fa-triangle-exclamation failed", job_icon(job)
        end

        it "shows aborted" do
          job.start
          job.abort

          assert_equal "fa-solid fa-ban aborted", job_icon(job)
        end

        it "handles scheduled special case" do
          job.run_at = 1.day.from_now

          assert_equal "fa-solid fa-clock scheduled", job_icon(job)
        end
      end

      describe "#job_upload_file_name" do
        let :job do
          RocketJob::Jobs::UploadFileJob.new(job_class_name: "RocketJob::Jobs::SimpleJob")
        end

        it "returns a local file name as is" do
          job.upload_file_name = "/var/sftp/archive/file.csv"

          assert_equal "/var/sftp/archive/file.csv", job_upload_file_name(job)
        end

        it "leaves out the credentials of a url" do
          job.upload_file_name = "sftp://user:secret@sftp.example.org/archive/file.csv"

          assert_equal "sftp://sftp.example.org/archive/file.csv", job_upload_file_name(job)
        end

        it "leaves out a String that is not a valid path, since its credentials cannot be found" do
          job = Struct.new(:upload_file_name).new("sftp://user:secret@sftp.example.org:port/archive/file.csv")

          assert_equal "(not a valid path)", job_upload_file_name(job)
        end

        it "returns nil when the job has no upload file name" do
          assert_nil job_upload_file_name(job)
        end

        describe "of a batch job" do
          let :job do
            DataImportJob.new
          end

          it "returns the file name of its input category, without its credentials" do
            job.input_category.file_name = "sftp://user:secret@sftp.example.org/archive/file.csv"

            assert_equal "sftp://sftp.example.org/archive/file.csv", job_upload_file_name(job)
          end

          it "returns nil when its input category has no file name" do
            assert_nil job_upload_file_name(job)
          end
        end
      end

      describe "#job_category_file_name" do
        let :job do
          DataImportJob.new
        end

        it "shows the file name without its credentials" do
          job.output_category.file_name = "sftp://user:secret@sftp.example.org/out/data.csv"

          assert_equal "sftp://sftp.example.org/out/data.csv", job_category_file_name(job.output_category)
        end

        it "shows a local file name as is" do
          job.input_category.file_name = "data.csv"

          assert_equal "data.csv", job_category_file_name(job.input_category)
        end
      end

      describe "#job_custom_fields" do
        let :job do
          RocketJob::Jobs::CopyFileJob.new(
            source_url:  "/exports/source.csv",
            target_url:  "sftp://user:secret@sftp.example.org/uploads/source.csv",
            target_args: {username: "jack", password: "other-secret"}
          )
        end

        it "shows urls without their credentials" do
          fields = job_custom_fields(job)

          assert_equal "/exports/source.csv", fields["source_url"]
          assert_equal "sftp://sftp.example.org/uploads/source.csv", fields["target_url"]
        end

        it "shows the arguments of a path without their secrets" do
          assert_equal({"username" => "jack", "password" => "[FILTERED]"}, job_custom_fields(job)["target_args"].deep_stringify_keys)
        end

        it "leaves out the fields that are displayed elsewhere" do
          assert_not job_custom_fields(job).key?("priority")
        end

        it "does not change the job" do
          job_custom_fields(job)

          assert_equal "sftp://user:secret@sftp.example.org/uploads/source.csv", job.target_url
          assert_includes job.attributes.keys, "priority"
        end

        describe "of a job with time fields" do
          let :job do
            TimeFieldsJob.new(reported_at: Time.utc(2026, 12, 13, 18, 31), due_on: Date.new(2026, 12, 13))
          end

          it "shows a time in the application's time zone" do
            Time.use_zone("Eastern Time (US & Canada)") do
              reported_at = job_custom_fields(job)["reported_at"]

              assert_equal Time.utc(2026, 12, 13, 18, 31), reported_at
              assert_equal "EST", reported_at.zone
            end
          end

          it "shows a date as its date, rather than as the evening before" do
            Time.use_zone("Eastern Time (US & Canada)") do
              due_on = job_custom_fields(job)["due_on"]

              # As the job page shows it. Compared as a Date, ActiveSupport finds a time at midnight UTC equal to it.
              assert_instance_of Date, due_on
              assert_equal "2026-12-13", due_on.to_s
            end
          end
        end
      end

      describe "#jobs_states" do
        it "returns the states" do
          assert_equal %w[queued running completed paused failed aborted], job_states
        end
      end

      describe "#job_states_with_scheduled" do
        it "returns the states with scheduled" do
          assert_equal %w[scheduled queued running completed paused failed aborted], job_states_with_scheduled
        end
      end

      describe "#job_counts_by_state" do
        it "returns job counts for a state" do
          RocketJob::Job.delete_all
          RocketJob::Jobs::SimpleJob.create!

          assert_equal 1, job_counts_by_state(:queued), RocketJob::Job.counts_by_state
          assert_equal 0, job_counts_by_state(:running), RocketJob::Job.counts_by_state
        end
      end

      describe "#job_total_slices" do
        it "returns nil when the record count is unknown" do
          assert_nil job_total_slices(KaboomBatchJob.new)
        end

        it "divides the record count by the slice size, rounding up" do
          job = KaboomBatchJob.new
          job.input_category.slice_size = 100
          job.record_count = 250

          assert_equal 3, job_total_slices(job)
        end
      end

      describe "#job_slice_stats" do
        let :batch_job do
          job = KaboomBatchJob.new
          job.input_category.slice_size = 1
          job.upload do |stream|
            stream << "first record"
            stream << "second record"
            stream << "third record"
          end
          job.save!
          job
        end

        after do
          RocketJob::Job.delete_all
        end

        it "returns the four ordered buckets" do
          labels = job_slice_stats(batch_job).map(&:first)

          assert_equal %w[Queued Active Failed Completed], labels
        end

        it "counts every uploaded slice as queued" do
          queued = job_slice_stats(batch_job).find { |bucket| bucket.first == "Queued" }

          assert_equal 3, queued[2]
          assert_in_delta 100.0, queued[3], 0.01
        end

        it "derives completed slices from the total minus those still in the queue" do
          batch_job.input.first.start!
          stats     = job_slice_stats(batch_job)
          completed = stats.find { |bucket| bucket.first == "Completed" }
          active    = stats.find { |bucket| bucket.first == "Active" }

          assert_equal 1, active[2]
          assert_equal 0, completed[2]
        end

        it "reports zero percentages when nothing is known" do
          percents = job_slice_stats(KaboomBatchJob.new).map(&:last)

          assert_equal [0, 0, 0, 0], percents
        end
      end

      describe "#job_action_link" do
        let(:action) { "abort" }
        let(:http_method) { :patch }
        let(:path) { "/jobs/42/#{action}" }
        let(:action_link) { job_action_link(action, path, http_method) }

        it "uses the action as the label" do
          assert_match %r{>abort</a>}, action_link
        end

        it "links to the correct url" do
          assert_match %r{href="/jobs/42/abort"}, action_link
        end

        it "adds prompt for confirmation" do
          assert_match(/data-turbo-confirm="Are you sure you want to abort this job\?"/, action_link)
        end

        it "uses correct http method" do
          assert_match(/data-turbo-method="patch"/, action_link)
        end
      end

      describe "#job_state_name" do
        it "camelcases the @job state" do
          @job = RocketJob::Jobs::SimpleJob.new

          assert_equal "Queued", job_state_name(@job)
        end

        it "reflects the scheduled special case" do
          @job = RocketJob::Jobs::SimpleJob.new(run_at: 1.day.from_now)

          assert_equal "Scheduled", job_state_name(@job)
        end
      end

      describe "#job_state_time" do
        it "returns the run_at time when scheduled" do
          run_at = 1.day.from_now
          job    = RocketJob::Jobs::SimpleJob.new(run_at: run_at)

          assert_equal run_at.in_time_zone(Time.zone), job_state_time(job)
        end

        it "falls back to created_at for a queued job" do
          job = RocketJob::Jobs::SimpleJob.new

          assert_equal job.created_at.in_time_zone(Time.zone), job_state_time(job)
        end
      end

      describe "#job_estimated_time_left" do
        it "returns nil when the job is not running" do
          job = KaboomBatchJob.new(record_count: 100)

          assert_nil job_estimated_time_left(job)
        end

        it "returns nil when less than five percent complete" do
          job = KaboomBatchJob.new(record_count: 100)
          job.stub(:running?, true) do
            job.stub(:percent_complete, 1) do
              assert_nil job_estimated_time_left(job)
            end
          end
        end

        it "estimates the remaining duration once enough progress is made" do
          job = KaboomBatchJob.new(record_count: 100)
          job.stub(:running?, true) do
            job.stub(:percent_complete, 50) do
              job.stub(:seconds, 10.0) do
                assert_equal RocketJob.seconds_as_duration(10.0), job_estimated_time_left(job)
              end
            end
          end
        end
      end

      describe "#job_records_per_hour" do
        it "returns nil when the job is not completed" do
          job = KaboomBatchJob.new(record_count: 100)

          assert_nil job_records_per_hour(job)
        end

        it "returns records per hour for a completed job" do
          job = KaboomBatchJob.new(record_count: 100)
          job.stub(:completed?, true) do
            job.stub(:seconds, 60.0) do
              assert_equal 6000, job_records_per_hour(job)
            end
          end
        end
      end

      describe "#job_selected_class" do
        let(:job) { RocketJob::Jobs::SimpleJob.new }

        it "returns 'selected' when the job is the selected job" do
          assert_equal "selected", job_selected_class(job, job)
        end

        it "returns an empty string when no job is selected" do
          assert_equal "", job_selected_class(job, nil)
        end

        it "returns an empty string for a different job" do
          assert_equal "", job_selected_class(job, RocketJob::Jobs::SimpleJob.new)
        end
      end

      describe "#job_find_category" do
        let(:categories) { [{"name" => "main"}, {"name" => "errors"}] }

        it "returns nil when categories is nil" do
          assert_nil job_find_category(nil)
        end

        it "finds the matching category by name" do
          assert_equal({"name" => "errors"}, job_find_category(categories, :errors))
        end

        it "returns nil when no category matches" do
          assert_nil job_find_category(categories, :missing)
        end
      end

      describe "#record_escape_title" do
        it "describes a literal escaped backslash" do
          assert_equal "Literal backslash, escaped as \\\\", record_escape_title("\\\\")
        end

        it "names a known control byte" do
          assert_equal "Unprintable byte 0x00 (NUL)", record_escape_title("\\x00")
        end

        it "falls back for an unrecognized token" do
          assert_equal "Escaped byte", record_escape_title("nope")
        end
      end
    end
  end
end
