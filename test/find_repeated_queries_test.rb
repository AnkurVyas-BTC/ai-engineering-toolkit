# frozen_string_literal: true

require "test_helper"

class FindRepeatedQueriesTest < TestCase
  test "finds the repeated queries in a real Rails log" do
    result = check("check-queries", "find_repeated_queries.rb", in_folder: File.join(ROOT, "examples/library"))

    assert_equal 1, result.status
    assert_equal <<~TEXT, result.output.lines.first(5).join
      GET /overdue ran 37 queries
        12 times  SELECT "members".* FROM "members" WHERE "members"."id" = ? LIMIT ?
                  app/controllers/overdue_controller.rb:4
        12 times  SELECT "copies".* FROM "copies" WHERE "copies"."id" = ? LIMIT ?
                  app/controllers/overdue_controller.rb:4
    TEXT
    assert_equal 3, result.output.scan("12 times").size
    refute_includes result.output, "GET /books"
  end

  test "treats queries that differ only in their values as the same" do
    log = [3, 14, 15, 92].map do |id|
      "  Book Load (0.1ms)  SELECT * FROM books WHERE id IN (#{id}, 7) AND title = 'It''s #{id}'\n"
    end

    assert_includes queries(request("/books", log.join), "--min", "4").output,
                    "4 times  SELECT * FROM books WHERE id IN (?) AND title = ?\n"
  end

  test "reads queries that carry a comment from Rails, before or after" do
    log = Array.new(3) do |id|
      "  Book Load (0.1ms)  /*action='show',pid='#{id}'*/ SELECT * FROM books WHERE id = $1  [[\"id\", #{id}]]\n  " \
        "Book Load (0.1ms)  SELECT * FROM books WHERE id = $1 /*action='show',pid='#{id}'*/  [[\"id\", #{id}]]\n"
    end

    assert_includes queries(request("/books", log.join)).output, "6 times  SELECT * FROM books WHERE id = ?\n"
  end

  test "counts each request on its own, and reports the worst of the same kind once" do
    few = request("/members/1", load_member(1) * 6)
    many = request("/members/27?page=2", load_member(1) * 9)
    result = queries(few + many + (request("/ok", load_member(1) * 4) * 3))

    assert_equal ["GET /members/:id ran 9 queries"], result.output.scan(/^GET .*/)
  end

  test "does not blame a request for queries that ran after it, such as from the console" do
    log = request("/", load_member(1)) + (load_member(1) * 9)

    assert_equal(["No query ran 5 times or more in one request or job (1 checked).\n", ""],
                 queries(log).then { |result| [result.output, result.error] })
  end

  test "does not count cached queries, transactions or Rails' own" do
    log = (load_member(1, name: "CACHE Member Load") * 9) +
          ("  TRANSACTION (0.1ms)  BEGIN\n  ActiveRecord::SchemaMigration Load (0.1ms)  SELECT 1\n" * 9) + load_member(1)
    result = queries(request("/", log))

    assert_equal ["No query ran 5 times or more in one request or job (1 checked).\n", 0], [result.output, result.status]
  end

  test "keeps tagged requests apart when they overlap" do
    one = "[0c9a1f5e-1111-4222-8333-444455556666] "
    two = "[0c9a1f5e-9999-4222-8333-444455556666] "
    log = "#{one}Started GET \"/a\" for ::1\n#{two}Started GET \"/b\" for ::1\n"
    3.times { |i| log << load_member(i, tag: one) << load_member(i, tag: two) }

    assert_equal 0, queries(log).status
    assert_includes_all queries(log, "--min", "3").output, "GET /a ran 3 queries", "GET /b ran 3 queries"
  end

  test "warns when requests overlap and cannot be told apart" do
    log = "Started GET \"/a\" for ::1\nStarted GET \"/b\" for ::1\n#{load_member(1) * 6}#{"Completed 200 OK in 5ms\n" * 2}"

    assert_includes queries(log).error, "config.log_tags = [:request_id]"
  end

  test "reads background jobs" do
    tag = "[ActiveJob] [ReminderJob] [0c9a1f5e-1111-4222-8333-444455556666] "
    log = "#{tag}Performing ReminderJob (Job ID: 0c9a) from Async(default)\n" \
          "#{load_member(1, tag:) * 7}#{tag}Performed ReminderJob\n"

    assert_equal "ReminderJob ran 7 queries", queries(log).lines.first
  end

  test "explains itself when the log has no queries or does not exist" do
    quiet = queries(request("/", ""))

    assert_equal [2, "No queries in log/development.log. Rails only logs them at debug level.\n"], [quiet.status, quiet.error]
    assert_equal "gone.log does not exist\n", check("check-queries", "find_repeated_queries.rb", "gone.log").error
    assert_equal 2, queries("x", "--min", "many").status
  end

  private

  def queries(log, *)
    write("log/development.log", log)
    check("check-queries", "find_repeated_queries.rb", *)
  end

  def load_member(id, tag: "", name: "Member Load")
    "#{tag}  #{name} (0.5ms)  SELECT \"members\".* FROM \"members\" WHERE \"members\".\"id\" = $1 LIMIT $2  " \
      "[[\"id\", #{id}], [\"LIMIT\", 1]]\n#{tag}  ↳ app/models/loan.rb:4:in 'block in Loan#x'\n"
  end

  def request(path, body)
    "Started GET \"#{path}\" for ::1 at 2026-12-12\n#{body}Completed 200 OK in 5ms\n\n"
  end
end
