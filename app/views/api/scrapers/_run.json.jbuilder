# frozen_string_literal: true

json.id run.id
json.auto run.auto
json.state(
  if run.finished?
    "finished"
  elsif run.running?
    "running"
  else
    "queued"
  end
)
json.succeeded(run.finished? ? run.finished_successfully? : nil)
json.extract! run, :status_code, :git_revision, :queued_at, :started_at, :finished_at, :wall_time,
              :records_added, :records_changed, :records_removed, :records_unchanged
