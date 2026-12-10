# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'API V1 Financial Tasks', type: :request do
  let(:family) do
    Family.create!(name: 'API Family', currency: 'USD', locale: 'en', date_format: '%m-%d-%Y')
  end
  let(:user) do
    family.users.create!(
      email: 'api-user@example.com',
      password: 'password123',
      password_confirmation: 'password123',
      role: 'admin'
    )
  end
  let(:api_key) do
    ApiKey.create!(user: user, name: 'API Docs Key', key: ApiKey.generate_secure_key, scopes: %w[read_write], source: 'web')
  end
  let(:'X-Api-Key') { api_key.plain_key }
  let(:member) do
    family.users.create!(
      email: 'api-member@example.com',
      password: 'password123',
      password_confirmation: 'password123',
      role: 'member'
    )
  end
  let(:member_api_key) do
    ApiKey.create!(user: member, name: 'Member Docs Key', key: ApiKey.generate_secure_key, scopes: %w[read_write], source: 'web')
  end
  let(:account) do
    Account.create!(family: family, owner: user, name: 'Test Checking', balance: 1000, currency: 'USD', accountable: Depository.new)
  end
  let(:kind) { family.financial_task_kinds.create!(name: 'Pay card') }
  let(:occurrence) do
    bill = family.recurring_transactions.create!(
      account: account, name: 'Visa card', amount: 300, dedup_scope: 'Visa card 300', currency: 'USD',
      expected_day_of_month: Date.current.day, last_occurrence_date: 1.month.ago.to_date,
      next_expected_date: Date.current, status: 'active'
    )
    bill.recurring_occurrences.delete_all
    kind.kind_bills.create!(recurring_transaction: bill)
    bill.recurring_occurrences.create!(family: family, original_due_on: Date.current + 3, due_on: Date.current + 3, currency: 'USD')
  end
  let(:run) { kind.start_run!(occurrence: occurrence) }

  path '/api/v1/financial_tasks/runs/to_relay' do
    get 'List runs to relay to Aside' do
      description "The family's runs with Aside that the box's task relay has not yet taken, oldest first, " \
                  'each with what its job needs. Requires a family admin.'
      tags 'Financial Tasks'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'

      response '200', 'runs to relay' do
        schema '$ref' => '#/components/schemas/FinancialTaskRunCollection'
        before { run }
        run_test!
      end

      response '401', 'unauthorized' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:'X-Api-Key') { nil }
        run_test!
      end

      response '403', 'not a family admin' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:'X-Api-Key') { member_api_key.plain_key }
        run_test!
      end
    end
  end

  path '/api/v1/financial_tasks/runs/{id}/take' do
    parameter name: :id, in: :path, type: :string, format: :uuid, required: true

    post 'Take a run to send Aside its job' do
      description 'Marks the run taken so Aside gets one job for it. Requires a family admin and the read_write scope.'
      tags 'Financial Tasks'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'

      response '200', 'run taken' do
        schema '$ref' => '#/components/schemas/FinancialTaskRunResponse'
        let(:id) { run.id }
        run_test!
      end

      response '409', 'already taken or no longer with Aside' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:id) { run.tap(&:take!).id }
        run_test!
      end

      response '404', 'run not found' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:id) { SecureRandom.uuid }
        run_test!
      end
    end
  end

  path '/api/v1/financial_tasks/runs/{id}/report' do
    parameter name: :id, in: :path, type: :string, format: :uuid, required: true

    post "Write a run's report" do
      description "Ends a run with Aside: done or stopped with Aside's report, or stopped because Aside could not be " \
                  'reached (unreachable, which takes no report). Requires a family admin and the read_write scope.'
      tags 'Financial Tasks'
      security [ { apiKeyAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'
      parameter name: :body, in: :body, required: true, schema: {
        type: :object,
        required: %w[outcome],
        properties: {
          outcome: { type: :string, enum: %w[done stopped unreachable] },
          report: { '$ref' => '#/components/schemas/FinancialTaskReport' }
        }
      }

      let(:id) { run.id }

      response '200', 'report written' do
        schema '$ref' => '#/components/schemas/FinancialTaskRunResponse'
        let(:body) do
          {
            outcome: 'done',
            report: {
              summary: 'Paid USD 300 from Test Checking.',
              steps: [
                { kind: 'wait', text: 'the bank code from your phone', minutes: 2 },
                { kind: 'payment', amount: '300', currency: 'USD', payee: 'Visa card', account: 'Test Checking',
                  approved_at: Time.current.iso8601, decision: 'aside-decision-1' }
              ],
              script_change: 'The pay button moved.',
              aside_url: 'https://aside.example.com/tasks/1'
            }
          }
        end
        run_test!
      end

      response '409', 'the run already ended' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:id) { run.tap(&:unreachable!).id }
        let(:body) { { outcome: 'stopped' } }
        run_test!
      end

      response '422', 'unknown outcome' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:body) { { outcome: 'paused' } }
        run_test!
      end
    end
  end

  path '/api/v1/financial_tasks/coming_due' do
    get 'List bills coming due to pay by hand' do
      description 'Each open occurrence of a bill not on autopay that a task kind pays, due within 14 days or past due ' \
                  'and not paid, earliest first, with whether a run was started for it. Requires a family admin.'
      tags 'Financial Tasks'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'

      response '200', 'bills coming due' do
        schema '$ref' => '#/components/schemas/FinancialTaskComingDueCollection'
        before { occurrence }
        run_test!
      end

      response '403', 'not a family admin' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:'X-Api-Key') { member_api_key.plain_key }
        run_test!
      end
    end
  end
end
