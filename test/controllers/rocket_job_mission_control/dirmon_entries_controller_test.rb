require_relative "../../test_helper"
require_relative "../../compare_hashes"

module RocketJobMissionControl
  class DirmonEntriesControllerTest < ActionController::TestCase
    # A job that a Dirmon entry can start, since it receives the file in `full_file_name`, with a path in its
    # properties, which can include credentials.
    class CopyToJob < RocketJob::Job
      field :full_file_name, type: String
      field :target_url, type: String, user_editable: true, path: true

      def perform
      end
    end

    # A batch job whose main input category is read through a contract, see RocketJob::Batch::Contracts.
    class ContractJob < RocketJob::Job
      include RocketJob::Batch

      input_contract do
        field :id,     :integer, required: true
        field :amount, :number,  decimals: 2
      end

      def perform(order)
        order.id
      end
    end

    describe DirmonEntriesController do
      before do
        set_role(:admin)
        RocketJob::DirmonEntry.delete_all
      end

      # A Dirmon entry's job class must be able to receive a file, see RocketJob::DirmonEntry.
      let :job_class_name do
        "DataImportJob"
      end

      let :existing_dirmon_entry do
        RocketJob::DirmonEntry.create!(
          name:           "Existing path test",
          job_class_name: job_class_name,
          pattern:        "existing_path"
        )
      end

      let :sftp_dirmon_entry do
        RocketJob::DirmonEntry.create!(
          name:              "SFTP path test",
          job_class_name:    job_class_name,
          pattern:           "sftp://user:secret@sftp.example.org/in/*.csv",
          archive_directory: "sftp://user:secret@sftp.example.org/archive"
        )
      end

      dirmon_entry_states = RocketJob::DirmonEntry.aasm.states.collect(&:name)

      let :one_dirmon_entry_for_every_state do
        dirmon_entry_states.collect do |state|
          RocketJob::DirmonEntry.create!(
            name:           "Test_for_state_#{state}",
            job_class_name: job_class_name,
            pattern:        "path_for_state_#{state}",
            state:          state
          )
        end
      end

      describe "PATCH #enable" do
        describe "when transition is allowed" do
          before do
            patch :enable, params: {id: existing_dirmon_entry.id}
          end

          it do
            assert_redirected_to dirmon_entry_path(existing_dirmon_entry)
          end

          it "changes the state to enabled" do
            assert_predicate existing_dirmon_entry.reload, :enabled?
          end
        end

        describe "when transition is not allowed" do
          before do
            existing_dirmon_entry.enable!
            patch :enable, params: {id: existing_dirmon_entry.id}
          end

          it "shows the entry again with a status that Turbo renders" do
            assert_response :unprocessable_content
          end

          it "says the entry's state" do
            assert_equal "#{I18n.t('dirmon_entry.enable.failure')} #{I18n.t('dirmon_entry.state', state: 'enabled')}", flash[:danger]
          end
        end

        describe "when the entry is not valid" do
          before do
            # Writes the job class without validating it, as when the class was removed after the entry was saved.
            existing_dirmon_entry.set(job_class_name: "NoSuchJob")
            patch :enable, params: {id: existing_dirmon_entry.id}
          end

          it "shows the entry again with a status that Turbo renders" do
            assert_response :unprocessable_content
          end

          it "says why" do
            assert_includes flash[:danger], I18n.t("dirmon_entry.enable.failure")
            assert_includes flash[:danger], "NoSuchJob"
          end

          it "keeps its state" do
            assert_predicate existing_dirmon_entry.reload, :pending?
          end
        end
      end

      describe "PATCH #disable" do
        describe "when transition is allowed" do
          before do
            existing_dirmon_entry.enable!
            patch :disable, params: {id: existing_dirmon_entry.id}
          end

          it do
            assert_redirected_to dirmon_entry_path(existing_dirmon_entry)
          end

          it "changes the state to disabled" do
            assert_predicate existing_dirmon_entry.reload, :disabled?
          end
        end

        describe "when transition is not allowed" do
          before do
            patch :disable, params: {id: existing_dirmon_entry.id}
          end

          it "shows the entry again with a status that Turbo renders" do
            assert_response :unprocessable_content
          end

          it "says the entry's state" do
            assert_equal "#{I18n.t('dirmon_entry.disable.failure')} #{I18n.t('dirmon_entry.state', state: 'pending')}", flash[:danger]
          end
        end

        describe "when the entry is not valid" do
          before do
            existing_dirmon_entry.enable!
            # Writes the job class without validating it, as when the class was removed after the entry was saved.
            existing_dirmon_entry.set(job_class_name: "NoSuchJob")
            patch :disable, params: {id: existing_dirmon_entry.id}
          end

          it "shows the entry again with a status that Turbo renders" do
            assert_response :unprocessable_content
          end

          it "says why" do
            assert_includes flash[:danger], I18n.t("dirmon_entry.disable.failure")
            assert_includes flash[:danger], "NoSuchJob"
          end

          it "keeps its state" do
            assert_predicate existing_dirmon_entry.reload, :enabled?
          end
        end
      end

      describe "changing the state of an entry whose properties Rocket Job 8 no longer accepts" do
        def save_removed_option(state)
          existing_dirmon_entry.state      = state
          existing_dirmon_entry.properties = {"input_categories" => [{"name" => "main", "allowed_columns" => %w[name]}]}
          existing_dirmon_entry.save!(validate: false)
        end

        it "shows why it cannot be enabled" do
          save_removed_option(:disabled)
          patch :enable, params: {id: existing_dirmon_entry.id}

          assert_response :unprocessable_content
          assert_includes flash[:danger], "allowed_columns was removed in Rocket Job v8"
          assert_predicate existing_dirmon_entry.reload, :disabled?
        end

        it "shows why it cannot be disabled" do
          save_removed_option(:enabled)
          patch :disable, params: {id: existing_dirmon_entry.id}

          assert_response :unprocessable_content
          assert_includes flash[:danger], "allowed_columns was removed in Rocket Job v8"
          assert_predicate existing_dirmon_entry.reload, :enabled?
        end
      end

      describe "GET #new" do
        let(:entry_params) { {} }

        before do
          get :new, params: entry_params
        end

        it "succeeds" do
          assert_response :success
        end

        it "assigns a new entry" do
          assert_predicate assigns(:dirmon_entry), :present?
          assert_not assigns(:dirmon_entry).persisted?
        end

        describe "with form params" do
          let(:entry_params) { {rocket_job_dirmon_entry: {name: "new entry"}} }

          it "succeeds" do
            assert_response :success
          end

          it "assigns the params to new entry" do
            assert_equal "new entry", assigns(:dirmon_entry).name
          end

          describe "with a valid job_class_name" do
            let(:entry_params) { {rocket_job_dirmon_entry: {job_class_name: "NoParamsJob"}} }

            it "succeeds" do
              assert_response :success
            end

            it "assigns the job class" do
              assert_equal "NoParamsJob", assigns(:dirmon_entry).job_class_name
            end
          end

          describe "with an invalid job_class_name" do
            let(:entry_params) { {rocket_job_dirmon_entry: {job_class_name: "BadJob"}} }

            it "succeeds" do
              assert_response :success
            end

            it "adds an error" do
              assert_predicate assigns(:dirmon_entry).errors[:job_class_name], :present?
            end
          end

          describe "with a batch job_class_name" do
            let(:entry_params) { {rocket_job_dirmon_entry: {job_class_name: "DataImportJob"}} }

            it "shows the encoding of the files, and what to do with invalid characters" do
              assert_match(/input_categories_attributes\]\[[^\]]*\]\[encoding\]/, response.body)
              assert_match(/input_categories_attributes\]\[[^\]]*\]\[invalid_characters\]/, response.body)
              assert_match(/output_categories_attributes\]\[[^\]]*\]\[encoding\]/, response.body)
            end

            it "shows the schema of each category" do
              assert_match(/<textarea[^>]*input_categories_attributes\]\[[^\]]*\]\[schema\]/, response.body)
              assert_match(/<textarea[^>]*output_categories_attributes\]\[[^\]]*\]\[schema\]/, response.body)
            end

            it "shows validate_rows of each input category, rather than mode" do
              assert_match(/<select[^>]*input_categories_attributes\]\[[^\]]*\]\[validate_rows\]/, response.body)
              assert_no_match(/input_categories_attributes\]\[[^\]]*\]\[mode\]/, response.body)
            end
          end
        end
      end

      describe "PATCH #update" do
        describe "with valid parameters" do
          before do
            params = {id: existing_dirmon_entry.id, rocket_job_dirmon_entry: {pattern: "the_path2", job_class_name: job_class_name}}
            patch :update, params: params
          end

          it "redirects to the updated entry" do
            assert_redirected_to dirmon_entry_path(existing_dirmon_entry)
          end

          it "updates the entry" do
            assert_equal "the_path2", existing_dirmon_entry.reload.pattern
          end
        end

        describe "with invalid parameters" do
          before do
            params = {id: existing_dirmon_entry.id, rocket_job_dirmon_entry: {job_class_name: "FakeAndBadJob"}}
            patch :update, params: params
          end

          it "renders the edit template" do
            assert_response :unprocessable_content
          end

          it "alerts the user" do
            assert_select "div.alert-danger div.message", "job_class_name: Job FakeAndBadJob must be defined and inherit from RocketJob::Job"
          end
        end

        describe "for an entry whose job class was removed" do
          let(:saved_properties) { {"priority" => 42} }

          before do
            # Writes the job class without validating it, as when the class was removed after the entry was saved.
            existing_dirmon_entry.set(job_class_name: "NoSuchJob", properties: saved_properties)
            patch :update, params: {id: existing_dirmon_entry.id, rocket_job_dirmon_entry: {properties: {priority: "12"}}}
          end

          it "says why it cannot be saved" do
            assert_response :unprocessable_content
            assert_select "div.alert-danger div.message", "job_class_name: Job NoSuchJob must be defined and inherit from RocketJob::Job"
          end

          it "keeps the saved properties" do
            assert_equal saved_properties, existing_dirmon_entry.reload.properties
          end
        end

        describe "with a schema that is not valid JSON" do
          let :saved_properties do
            {"input_categories" => [{"name" => "main", "format" => "csv", "schema" => {"fields" => [{"name" => "saved"}]}}]}
          end

          before do
            existing_dirmon_entry.update!(properties: saved_properties)
            patch :update, params: {
              id:                      existing_dirmon_entry.id,
              rocket_job_dirmon_entry: {
                properties: {input_categories_attributes: {"0" => {name: "main", format: "csv", schema: "{ bad json"}}}
              }
            }
          end

          it "renders the edit template" do
            assert_response :unprocessable_content
          end

          it "says why" do
            assert_select "div.alert-danger div.message", /\Aproperties: Schema is not valid JSON/
          end

          it "keeps the saved properties" do
            assert_equal saved_properties, existing_dirmon_entry.reload.properties
          end
        end

        describe "the encoding of a batch job's files" do
          let :import_dirmon_entry do
            RocketJob::DirmonEntry.create!(
              name:           "Import",
              job_class_name: "DataImportJob",
              pattern:        "import/*.csv",
              properties:     {input_categories: [{name: "main", encoding: "Windows-1252"}]}
            )
          end

          def update_encoding(encoding)
            patch :update, params: {
              id:                      import_dirmon_entry.id,
              rocket_job_dirmon_entry: {properties: {input_categories_attributes: {"0" => {name: "main", encoding: encoding}}}}
            }
          end

          it "is changed" do
            update_encoding("ISO-8859-1")

            assert_redirected_to dirmon_entry_path(import_dirmon_entry)
            assert_equal "ISO-8859-1", import_dirmon_entry.reload.properties["input_categories"].first["encoding"]
          end

          it "is cleared when it is left blank" do
            update_encoding("")

            assert_redirected_to dirmon_entry_path(import_dirmon_entry)
            assert_nil import_dirmon_entry.reload.properties["input_categories"]
          end

          describe "that is not valid" do
            before do
              update_encoding("UTF-16")
            end

            it "is not saved" do
              assert_template :edit
              assert_equal "Windows-1252", import_dirmon_entry.reload.properties["input_categories"].first["encoding"]
            end

            it "shows why" do
              assert_includes response.body, "Input category main: Encoding"
              assert_includes response.body, "so name its byte order, such as UTF-16LE"
            end
          end
        end

        describe "for a batch job" do
          let :saved_properties do
            {
              "region"            => "eu-west",
              "input_categories"  => [
                {
                  "name"       => "main",
                  "format"     => "psv",
                  "file_name"  => "sftp://user:secret@example.com/in.csv",
                  "slice_size" => 10
                }
              ],
              "output_categories" => [{"name" => "main", "format" => "json", "nils" => true}]
            }
          end

          let :entry do
            RocketJob::DirmonEntry.create!(
              name:           "Batch",
              job_class_name: job_class_name,
              pattern:        "batch/*.csv",
              properties:     saved_properties
            )
          end

          # The properties that the edit form posts for the entry, unchanged, see dirmon_entries/_form.html.erb.
          let :form_properties do
            {
              description:                  "",
              log_level:                    "",
              priority:                     "50",
              region:                       "eu-west",
              throttle_group:               "",
              throttle_running_workers:     "",
              input_categories_attributes:  {
                "0" => {name: "main", format: "psv", schema: "", validate_rows: "", slice_size: "10"}
              },
              output_categories_attributes: {
                "1" => {name: "main", format: "json", schema: ""}
              }
            }
          end

          def update_properties(properties)
            patch :update, params: {id: entry.id, rocket_job_dirmon_entry: {name: "Renamed", properties: properties}}

            assert_redirected_to dirmon_entry_path(entry)
            entry.reload.properties
          end

          it "keeps the properties that its form does not show" do
            properties = update_properties(form_properties)
            input      = properties["input_categories"].first

            assert_equal "sftp://user:secret@example.com/in.csv", input["file_name"]
            assert properties["output_categories"].first["nils"]
          end

          it "keeps the properties that its form shows" do
            properties = update_properties(form_properties)
            input      = properties["input_categories"].first

            assert_equal "eu-west", properties["region"]
            assert_equal "psv", input["format"]
            assert_equal 10, input["slice_size"]
            assert_equal "json", properties["output_categories"].first["format"]
          end

          it "saves each category value with the type of its field" do
            input = update_properties(form_properties)["input_categories"].first

            assert_same 10, input["slice_size"]
          end

          it "removes a property that its form clears" do
            form_properties[:region] = ""
            form_properties[:input_categories_attributes]["0"][:slice_size] = ""
            properties = update_properties(form_properties)
            input      = properties["input_categories"].first

            assert_not properties.key?("region")
            assert_not input.key?("slice_size")
            assert_equal "sftp://user:secret@example.com/in.csv", input["file_name"]
          end

          it "removes a property that its form sets to the job class's default" do
            form_properties[:input_categories_attributes]["0"][:format]  = "csv"
            form_properties[:output_categories_attributes]["1"][:format] = "csv"
            properties = update_properties(form_properties)

            assert_not properties["input_categories"].first.key?("format")
            assert_equal({"name" => "main", "nils" => true}, properties["output_categories"].first)
          end

          # As Rocket Job 7 saved them, which Rocket Job 8 no longer accepts.
          def save_removed_options
            properties = saved_properties.deep_dup
            properties["input_categories"].first.merge!("allowed_columns" => %w[name age], "header_cleanser" => "none")
            entry.properties = properties
            entry.save!(validate: false)
          end

          it "shows why its options that Rocket Job 8 removed cannot be saved" do
            save_removed_options
            patch :update, params: {id: entry.id, rocket_job_dirmon_entry: {name: "Renamed", properties: form_properties}}

            assert_response :unprocessable_content
            assert_includes response.body, "allowed_columns, header_cleanser were removed in Rocket Job v8"
            assert_equal "Batch", entry.reload.name
          end

          it "keeps the options that Rocket Job 8 removed when its form gives a category a schema" do
            save_removed_options
            form_properties[:input_categories_attributes]["0"][:schema] = %({"fields": [{"name": "name"}]})
            patch :update, params: {id: entry.id, rocket_job_dirmon_entry: {properties: form_properties}}

            assert_response :unprocessable_content
            assert_includes response.body, "allowed_columns, header_cleanser were removed in Rocket Job v8"
            assert_equal [%w[name age], "none"],
                         entry.reload.properties["input_categories"].first.values_at("allowed_columns", "header_cleanser")
          end

          it "keeps every property when its form posts none" do
            patch :update, params: {id: entry.id, rocket_job_dirmon_entry: {name: "Renamed"}}

            assert_equal "Renamed", entry.reload.name
            assert_equal saved_properties, entry.properties
          end
        end
      end

      describe "POST #create" do
        describe "with valid parameters" do
          let(:dirmon_params) do
            {
              name:           "Test",
              pattern:        "/files/*",
              job_class_name: job_class_name,
              properties:     {description: "", priority: "42"}
            }
          end

          before do
            post :create, params: {rocket_job_dirmon_entry: dirmon_params}
          end

          it "creates the entry" do
            assert_predicate assigns(:dirmon_entry), :persisted?
          end

          it "has no errors" do
            assert_empty assigns(:dirmon_entry).errors.messages
          end

          it "redirects to created entry" do
            assert_redirected_to dirmon_entry_path(assigns(:dirmon_entry))
          end

          it "does not save blank properties" do
            assert_nil assigns(:dirmon_entry).properties[:description]
          end

          it "saves properties" do
            assert_equal "42", assigns(:dirmon_entry).properties[:priority]
          end

          describe "for a batch job" do
            let(:dirmon_params) do
              {
                name:           "Test",
                pattern:        "/files/*",
                job_class_name: "DataImportJob",
                properties:     {input_categories_attributes: {"0" => {name: "main", encoding: "Windows-1252", invalid_characters: "raise"}}}
              }
            end

            it "saves the encoding of the files, and what to do with invalid characters" do
              assert_predicate assigns(:dirmon_entry), :persisted?
              category = assigns(:dirmon_entry).properties[:input_categories].first

              assert_equal "Windows-1252", category[:encoding]
              assert_equal "raise", category[:invalid_characters]
            end
          end

          describe "for a batch job with a schema" do
            let(:dirmon_params) do
              {
                name:           "Test",
                pattern:        "/files/*",
                job_class_name: "DataImportJob",
                properties:     {input_categories_attributes: {"0" => {name: "main", schema: %({"fields": [{"name": "name"}]})}}}
              }
            end

            it "saves the schema of the files" do
              assert_predicate assigns(:dirmon_entry), :persisted?
              category = assigns(:dirmon_entry).properties[:input_categories].first

              assert_equal({"fields" => [{"name" => "name"}]}, category[:schema])
            end
          end

          describe "for a batch job that validates the rows of its files" do
            let(:dirmon_params) do
              {
                name:           "Test",
                pattern:        "/files/*",
                job_class_name: "DataImportJob",
                properties:     {input_categories_attributes: {"0" => {name: "main", validate_rows: "true"}}}
              }
            end

            it "saves validate_rows" do
              assert_predicate assigns(:dirmon_entry), :persisted?
              category = assigns(:dirmon_entry).properties[:input_categories].first

              # The Boolean, rather than the "true" of the form.
              assert_same true, category[:validate_rows]
            end
          end

          %i[name pattern job_class_name].each do |attribute|
            it "assigns the correct value for #{attribute}" do
              assert_equal dirmon_params[attribute], assigns(:dirmon_entry)[attribute]
            end
          end
        end

        describe "with invalid parameters" do
          let(:dirmon_params) do
            {
              name:           "Test",
              job_class_name: "FakeAndBadJob"
            }
          end

          before do
            post :create, params: {rocket_job_dirmon_entry: dirmon_params}
          end

          describe "on model attributes" do
            it "renders the new template" do
              assert_response :unprocessable_content
              assert_template :new
            end

            it "has errors on the entry" do
              assert_not assigns(:dirmon_entry).valid?
            end

            it "shows each error on its own line" do
              assert_select "div.alert-danger div.message", "job_class_name: Job FakeAndBadJob must be defined and inherit from RocketJob::Job"
              assert_select "div.alert-danger div.message", "pattern: can't be blank"
              assert_not_includes response.body, "[&quot;"
            end
          end
        end

        # Such as a job class name changed after the form showed the properties of another.
        %w[FakeAndBadJob String].each do |name|
          describe "with properties for #{name}, which is not a job class" do
            before do
              post :create, params: {
                rocket_job_dirmon_entry: {name: "Test", pattern: "test/*.csv", job_class_name: name, properties: {priority: "42"}}
              }
            end

            it "says why it cannot be saved, and only that" do
              assert_response :unprocessable_content
              assert_select "div.alert-danger div.message", count: 1
              assert_select "div.alert-danger div.message", "job_class_name: Job #{name} must be defined and inherit from RocketJob::Job"
            end
          end
        end
      end

      describe "GET #edit" do
        before do
          get :edit, params: {id: existing_dirmon_entry.id}
        end

        it "succeeds" do
          assert_response :success
        end

        it "assigns the entry" do
          assert_equal existing_dirmon_entry, assigns(:dirmon_entry)
        end
      end

      describe "an entry of a job with an input contract" do
        # The schema of a file without the field "id", which the contract requires.
        let(:schema_without_id) { {"fields" => [{"name" => "amount"}]} }

        # Why Rocket Job does not save an entry with that schema, see RocketJob::Batch::Contracts.property_errors.
        let :contract_error do
          /\Aproperties: Input category main: The schema of the file does not meet the contract: it has no field for the field "id"/
        end

        let :contract_entry do
          RocketJob::DirmonEntry.create!(name: "Orders", job_class_name: ContractJob.name, pattern: "orders/*.csv")
        end

        # The properties that the form posts with the supplied schema.
        def schema_properties(schema)
          {input_categories_attributes: {"0" => {name: "main", format: "auto", schema: JSON.generate(schema)}}}
        end

        it "is created with a schema that meets the contract" do
          schema = {"fields" => [{"name" => "id", "type" => "integer", "required" => true}, {"name" => "amount"}]}
          post :create, params: {
            rocket_job_dirmon_entry: {
              name: "Orders", pattern: "orders/*.csv", job_class_name: ContractJob.name, properties: schema_properties(schema)
            }
          }
          entry = RocketJob::DirmonEntry.where(name: "Orders").first

          assert_response :redirect
          assert_redirected_to dirmon_entry_path(entry)
          assert_equal schema, entry.properties["input_categories"].first["schema"]
        end

        it "is not created with a schema that does not meet the contract, and shows why" do
          post :create, params: {
            rocket_job_dirmon_entry: {
              name:           "Orders",
              pattern:        "orders/*.csv",
              job_class_name: ContractJob.name,
              properties:     schema_properties(schema_without_id)
            }
          }

          assert_response :unprocessable_content
          assert_template :new
          assert_select "div.alert-danger div.message", contract_error
          assert_not RocketJob::DirmonEntry.where(name: "Orders").exists?
        end

        it "is not updated with a schema that does not meet the contract, and shows why" do
          patch :update, params: {id: contract_entry.id, rocket_job_dirmon_entry: {properties: schema_properties(schema_without_id)}}

          assert_response :unprocessable_content
          assert_template :edit
          assert_select "div.alert-danger div.message", contract_error
          assert_empty contract_entry.reload.properties
        end

        it "is not copied with a schema that does not meet the contract, and shows why" do
          patch :replicate, params: {
            id:                      contract_entry.id,
            rocket_job_dirmon_entry: {name: "Copied", pattern: "copied/*.csv", properties: schema_properties(schema_without_id)}
          }

          assert_response :unprocessable_content
          assert_template :copy
          assert_select "div.alert-danger div.message", contract_error
          assert_not RocketJob::DirmonEntry.where(name: "Copied").exists?
        end

        it "is not enabled once its schema no longer meets the contract, and shows why" do
          # Saved before a deploy changed the contract.
          contract_entry.set(properties: {"input_categories" => [{"name" => "main", "schema" => schema_without_id}]})
          patch :enable, params: {id: contract_entry.id}

          assert_response :unprocessable_content
          assert_includes flash[:danger], I18n.t("dirmon_entry.enable.failure")
          assert_includes flash[:danger], "Input category main: The schema of the file does not meet the contract"
          assert_predicate contract_entry.reload, :pending?
        end
      end

      describe "an entry whose properties cannot build a job" do
        # Rocket Job 7.2 raises for a category that only a subclass of the job class defines, which 7.1 accepted.
        let :unbuildable_entry do
          entry = RocketJob::DirmonEntry.new(
            name:           "Unbuildable",
            job_class_name: job_class_name,
            pattern:        "unbuildable/*.csv",
            properties:     {"input_categories" => [{"name" => "other", "format" => "csv"}]}
          )
          entry.save!(validate: false)
          entry
        end

        it "shows its page with its properties" do
          get :show, params: {id: unbuildable_entry.id}

          assert_response :success
          assert_select "td", "unbuildable/*.csv"
          assert_select "td label", "Input Categories:"
        end

        %i[edit copy].each do |action|
          it "shows its #{action} form with why its properties cannot be edited" do
            get action, params: {id: unbuildable_entry.id}

            assert_response :success
            assert_includes response.body, "Unknown Input Category: :other"
            assert_select "[name^='rocket_job_dirmon_entry[properties]']", 0
          end
        end

        it "is not saved, and shows why, since Rocket Job checks its properties when it is saved" do
          patch :update, params: {id: unbuildable_entry.id, rocket_job_dirmon_entry: {name: "Renamed"}}

          assert_response :unprocessable_content
          assert_includes response.body, "Input category other"
          unbuildable_entry.reload

          assert_equal [{"name" => "other", "format" => "csv"}], unbuildable_entry.properties["input_categories"]
        end
      end

      describe "an input category that validates its lines without validate_rows" do
        let :schema do
          {"fields" => [{"name" => "name"}]}
        end

        # The :hash mode with a schema validates the lines, which Rocket Job 8 reads as validate_rows: true. It no longer
        # accepts the mode, so the entry is saved as Rocket Job 7 saved it.
        let :hash_mode_entry do
          entry = RocketJob::DirmonEntry.new(
            name:           "Hash mode",
            job_class_name: job_class_name,
            pattern:        "hash_mode/*.csv",
            properties:     {"input_categories" => [{"name" => "main", "mode" => "hash", "schema" => schema}]}
          )
          entry.save!(validate: false)
          entry
        end

        def update_validate_rows(value)
          patch :update, params: {
            id:                      hash_mode_entry.id,
            rocket_job_dirmon_entry: {
              properties: {
                input_categories_attributes: {"0" => {name: "main", schema: schema.to_json, validate_rows: value}}
              }
            }
          }
          hash_mode_entry.reload
        end

        def validates_rows?(entry)
          entry.job_class.from_properties(entry.properties).input_category.upload_validates_rows?
        end

        it "shows validate_rows as true" do
          get :edit, params: {id: hash_mode_entry.id}

          assert_select "select[name$='[validate_rows]'] option[selected][value='true']"
        end

        it "saves validate_rows as the form shows it, in place of the mode" do
          entry = update_validate_rows("true")

          assert_equal({"name" => "main", "schema" => schema, "validate_rows" => true}, entry.properties["input_categories"].first)
          assert validates_rows?(entry)
        end

        it "leaves it to the job class when validate_rows is left blank" do
          entry = update_validate_rows("")

          assert_equal({"name" => "main", "schema" => schema}, entry.properties["input_categories"].first)
          assert_not validates_rows?(entry)
        end
      end

      describe "GET #show" do
        describe "with an invalid id" do
          before do
            get :show, params: {id: 42}
          end

          it "redirects" do
            assert_redirected_to dirmon_entries_path
          end

          it "adds a flash alert message" do
            assert_equal I18n.t("dirmon_entry.find.failure", id: 42), flash[:danger]
          end
        end

        describe "with a valid id" do
          before do
            get :show, params: {id: existing_dirmon_entry.id}
          end

          it "succeeds" do
            assert_response :success
          end

          it "assigns the entry" do
            assert_predicate assigns(:dirmon_entry), :present?
          end

          it "does not show that its storage is unavailable" do
            assert_not_includes response.body, "Storage Unavailable Since:"
          end
        end

        describe "with credentials in its pattern and archive directory" do
          before do
            get :show, params: {id: sftp_dirmon_entry.id}
          end

          it "shows them without the credentials" do
            assert_includes response.body, "sftp://sftp.example.org/in/*.csv"
            assert_includes response.body, "sftp://sftp.example.org/archive"
            assert_not_includes response.body, "secret"
          end
        end

        describe "with credentials in a path of its properties" do
          before do
            entry = RocketJob::DirmonEntry.create!(
              name:           "Copy test",
              job_class_name: CopyToJob.name,
              pattern:        "copy_path",
              properties:     {"target_url" => "sftp://user:secret@sftp.example.org/out/data.csv"}
            )
            get :show, params: {id: entry.id}
          end

          it "shows the path without the credentials" do
            assert_includes response.body, "sftp://sftp.example.org/out/data.csv"
            assert_not_includes response.body, "secret"
          end
        end

        describe "whose storage is unavailable" do
          it "shows since when" do
            existing_dirmon_entry.update!(state: :enabled, unavailable_at: Time.current - 120)
            get :show, params: {id: existing_dirmon_entry.id}

            assert_includes response.body, "Storage Unavailable Since:"
            assert_includes response.body, "#{RocketJob.seconds_as_duration(120)} ago"
          end

          it "does not show it once the entry is no longer scanned, such as when it is disabled" do
            existing_dirmon_entry.update!(state: :disabled, unavailable_at: Time.current - 120)
            get :show, params: {id: existing_dirmon_entry.id}

            assert_not_includes response.body, "Storage Unavailable Since:"
          end
        end
      end

      describe "GET #index json with credentials in a pattern" do
        before do
          sftp_dirmon_entry
          get :index, format: :json
        end

        it "shows the pattern without the credentials" do
          row = JSON.parse(response.body)["data"].first

          assert_equal "sftp://sftp.example.org/in/*.csv", row["2"]
          assert_not_includes response.body, "secret"
        end
      end

      describe "GET #index json searching a pattern with credentials" do
        def records_found(role, term)
          set_role(role)
          get :index, format: :json, params: {search: {value: term}}
          JSON.parse(response.body)["recordsFiltered"]
        end

        before do
          sftp_dirmon_entry
        end

        it "searches the pattern for a role that can edit an entry" do
          assert_equal 1, records_found(:dirmon, "user:secret")
        end

        it "does not search the pattern for a role that cannot see it as stored" do
          assert_equal 0, records_found(:view, "user:s")
          assert_equal 1, records_found(:view, "SFTP path")
        end
      end

      describe "DELETE #destroy" do
        describe "with a valid id" do
          before do
            delete :destroy, params: {id: existing_dirmon_entry.id}
          end

          it "redirects to index" do
            assert_redirected_to dirmon_entries_path
          end

          it "deletes the entry" do
            assert_not RocketJob::DirmonEntry.where(id: existing_dirmon_entry.id).exists?
          end
        end
      end

      describe "GET #copy" do
        before do
          get :copy, params: {id: existing_dirmon_entry.id}
        end

        it "succeeds" do
          assert_response :success
        end

        it "assigns the entry" do
          assert_equal existing_dirmon_entry, assigns(:dirmon_entry)
        end
      end

      describe "PATCH #replicate" do
        describe "with valid parameters" do
          before do
            patch :replicate, params: {
              id:                      existing_dirmon_entry.id,
              rocket_job_dirmon_entry: {
                name:           "Replicated entry",
                pattern:        "replicated_path",
                job_class_name: job_class_name,
                properties:     {}
              }
            }
          end

          it "redirects to the new entry" do
            new_entry = RocketJob::DirmonEntry.where(name: "Replicated entry").first

            assert_redirected_to dirmon_entry_path(new_entry)
          end

          it "creates a copy without destroying the original" do
            assert_predicate RocketJob::DirmonEntry.where(name: "Replicated entry"), :exists?
            assert_predicate RocketJob::DirmonEntry.where(id: existing_dirmon_entry.id), :exists?
          end
        end

        describe "for a batch job" do
          let :batch_entry do
            RocketJob::DirmonEntry.create!(
              name:           "Batch",
              job_class_name: job_class_name,
              pattern:        "batch/*.csv",
              properties:     {
                "region"           => "eu-west",
                "input_categories" => [{"name" => "main", "format" => "psv", "slice_size" => 10}]
              }
            )
          end

          it "keeps the properties that its form does not show, with those that it changes" do
            patch :replicate, params: {
              id:                      batch_entry.id,
              rocket_job_dirmon_entry: {
                name:       "Copied",
                pattern:    "copied/*.csv",
                properties: {region: "us-west", input_categories_attributes: {"0" => {name: "main", format: "psv"}}}
              }
            }
            copy = RocketJob::DirmonEntry.where(name: "Copied").first

            assert_equal(
              {
                "region"           => "us-west",
                "input_categories" => [{"name" => "main", "format" => "psv", "slice_size" => 10}]
              },
              copy.properties
            )
          end

          it "is not saved when the job class of the entry was removed" do
            # Writes the job class without validating it, as when the class was removed after the entry was saved.
            batch_entry.set(job_class_name: "NoSuchJob")
            patch :replicate, params: {
              id:                      batch_entry.id,
              rocket_job_dirmon_entry: {name: "Copied", pattern: "copied/*.csv", properties: {region: "us-west"}}
            }

            assert_response :unprocessable_content
            assert_select "div.alert-danger div.message", "job_class_name: Job NoSuchJob must be defined and inherit from RocketJob::Job"
            assert_not RocketJob::DirmonEntry.where(name: "Copied").exists?
          end

          it "is not saved when its form gives a schema that is not valid JSON" do
            patch :replicate, params: {
              id:                      batch_entry.id,
              rocket_job_dirmon_entry: {
                name:       "Copied",
                pattern:    "copied/*.csv",
                properties: {input_categories_attributes: {"0" => {name: "main", format: "psv", schema: "{ bad json"}}}
              }
            }

            assert_response :unprocessable_content
            assert_template :copy
            assert_select "div.alert-danger div.message", /\Aproperties: Schema is not valid JSON/
            assert_not RocketJob::DirmonEntry.where(name: "Copied").exists?
          end

          it "shows the saved schema again when its form gives a schema that is not valid JSON" do
            entry = RocketJob::DirmonEntry.create!(
              name:           "With a schema",
              job_class_name: job_class_name,
              pattern:        "schema/*.csv",
              properties:     {"input_categories" => [{"name" => "main", "schema" => {"fields" => [{"name" => "saved"}]}}]}
            )
            patch :replicate, params: {
              id:                      entry.id,
              rocket_job_dirmon_entry: {
                name:       "Copied",
                pattern:    "copied/*.csv",
                properties: {input_categories_attributes: {"0" => {name: "main", schema: "{ bad json"}}}
              }
            }

            assert_response :unprocessable_content
            assert_select "textarea[name*='[input_categories_attributes]'][name$='[schema]']", /"saved"/
          end
        end

        describe "of an entry whose storage is unavailable" do
          before do
            existing_dirmon_entry.enable!
            existing_dirmon_entry.update!(unavailable_at: Time.current - 120)
            patch :replicate, params: {
              id:                      existing_dirmon_entry.id,
              rocket_job_dirmon_entry: {name: "Replicated entry", pattern: "replicated_path", properties: {}}
            }
          end

          it "creates a pending copy, without the outage of the original" do
            new_entry = RocketJob::DirmonEntry.where(name: "Replicated entry").first

            assert_predicate new_entry, :pending?
            assert_nil new_entry.unavailable_at
            assert_equal job_class_name, new_entry.job_class_name
          end
        end

        describe "with invalid parameters" do
          before do
            patch :replicate, params: {
              id:                      existing_dirmon_entry.id,
              rocket_job_dirmon_entry: {name: "Broken", job_class_name: "FakeAndBadJob"}
            }
          end

          it "re-renders the copy form" do
            assert_response :unprocessable_content
            assert_template :copy
          end

          it "carries the validation errors on the entry" do
            assert_predicate assigns(:dirmon_entry).errors, :present?
          end

          it "shows each error on its own line" do
            assert_select "div.alert-danger div.message", "job_class_name: Job FakeAndBadJob must be defined and inherit from RocketJob::Job"
            assert_select "div.alert-danger div.message", "pattern: has already been taken"
            assert_not_includes response.body, "[&quot;"
          end
        end
      end

      ([:index] + dirmon_entry_states).each do |state|
        describe "GET ##{state}" do
          describe "html" do
            describe "with no #{state} entries" do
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

            describe "with #{state} entries" do
              before do
                one_dirmon_entry_for_every_state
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
            describe "with #{state} entries" do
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

            describe "with #{state} entries" do
              before do
                one_dirmon_entry_for_every_state
                get state, format: :json
              end

              it "succeeds" do
                assert_response :success
                json          = JSON.parse(response.body)
                expected_data = {
                  pending:  {
                    "0"           => "        <a href=\"/dirmon_entries/#{RocketJob::DirmonEntry.pending.first.id}\">\n          <i class=\"fa-solid fa-cogs pending\" style=\"font-size: 75%\" title=\"pending\"></i>\n          Test_for_state_pending\n        </a>\n",
                    "1"           => job_class_name,
                    "2"           => "path_for_state_pending",
                    "DT_RowClass" => "rjmc-card callout callout-pending"
                  },
                  enabled:  {
                    "0"           => "        <a href=\"/dirmon_entries/#{RocketJob::DirmonEntry.enabled.first.id}\">\n          <i class=\"fa-solid fa-circle-check enabled\" style=\"font-size: 75%\" title=\"enabled\"></i>\n          Test_for_state_enabled\n        </a>\n",
                    "1"           => job_class_name,
                    "2"           => "path_for_state_enabled",
                    "DT_RowClass" => "rjmc-card callout callout-enabled"
                  },
                  failed:   {
                    "0"           => "        <a href=\"/dirmon_entries/#{RocketJob::DirmonEntry.failed.first.id}\">\n          <i class=\"fa-solid fa-triangle-exclamation failed\" style=\"font-size: 75%\" title=\"failed\"></i>\n          Test_for_state_failed\n        </a>\n",
                    "1"           => job_class_name,
                    "2"           => "path_for_state_failed",
                    "DT_RowClass" => "rjmc-card callout callout-failed"
                  },
                  disabled: {
                    "0"           => "        <a href=\"/dirmon_entries/#{RocketJob::DirmonEntry.disabled.first.id}\">\n          <i class=\"fa-solid fa-ban disabled\" style=\"font-size: 75%\" title=\"disabled\"></i>\n          Test_for_state_disabled\n        </a>\n",
                    "1"           => job_class_name,
                    "2"           => "path_for_state_disabled",
                    "DT_RowClass" => "rjmc-card callout callout-disabled"
                  }
                }

                assert_equal 0, json["draw"]
                if state == :index
                  assert_equal 4, json["recordsTotal"]
                  assert_equal 4, json["recordsFiltered"]
                  assert_equal [expected_data[:disabled], expected_data[:enabled], expected_data[:failed], expected_data[:pending]], json["data"]
                else
                  assert_equal 1, json["recordsTotal"]
                  assert_equal 1, json["recordsFiltered"]
                  assert_equal [expected_data[state]], json["data"]
                end
              end
            end
          end
        end
      end

      # Turbo sends an action link with its own verb, which fetch keeps across a 302, but not across a 303.
      describe "a redirect from an action link" do
        it "is a 303 for an entry that is not found" do
          patch :enable, params: {id: 42}

          assert_response :see_other
          assert_redirected_to dirmon_entries_path
        end

        # The rescue only redirects outside of development and test.
        it "is a 303 for a role that may not act on the entry" do
          set_role(:operator)
          Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new("production")) do
            delete :destroy, params: {id: existing_dirmon_entry.id}
          end

          assert_response :see_other
          assert_redirected_to dirmon_entries_path
          assert_equal "Access not authorized.", flash[:danger]
        end
      end

      describe "role base authentication control" do
        let(:dirmon_params) do
          {
            name:           "Test",
            pattern:        "/files/*",
            job_class_name: job_class_name,
            properties:     {description: "", priority: "42"}
          }
        end

        %i[index disabled enabled failed pending].each do |method|
          it "#{method} has read only default access" do
            get method, format: :json

            assert_response :success
          end
        end

        # PATCH
        %i[enable disable update].each do |method|
          describe method.to_s do
            %i[admin editor operator manager dirmon].each do |role|
              it "allows role #{role} to access #{method}" do
                set_role(role)
                patch :enable, params: {id: existing_dirmon_entry.id}

                assert_response(:redirect)
              end
            end
          end
        end

        # POST
        %i[admin editor operator manager dirmon].each do |role|
          it "creates dirmon entry" do
            set_role(role)
            post :create, params: {rocket_job_dirmon_entry: dirmon_params}

            assert_response(:redirect)
          end
        end

        it "deletes dirmon entry" do
          set_role(:admin)
          delete :destroy, params: {id: existing_dirmon_entry.id}

          assert_response(:redirect)
        end

        %i[editor operator manager dirmon].each do |role|
          it "raises authentication error for #{role}" do
            set_role(role)
            assert_raises AccessGranted::AccessDenied do
              delete :destroy, params: {id: existing_dirmon_entry.id}
            end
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
