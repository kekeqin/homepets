-- PostgreSQL. Dates are the local calendar days recorded by the app.
-- Keep only fully observed return windows, including for users in UTC-12.
WITH calendar AS (
  SELECT ((CURRENT_TIMESTAMP AT TIME ZONE 'UTC') - interval '12 hours')::date AS first_open_day
), first_visit AS (
  SELECT user_id, min(day) AS joined FROM personalvisit GROUP BY user_id
), goals AS (
  SELECT g.user_id, min(t.day) AS first_checked_in
  FROM dailygoal g JOIN checkin t ON t.goal_id = g.id
  GROUP BY g.user_id
), trips AS (
  SELECT user_id, min(day) AS first_departed, min(read_on) AS first_read,
         bool_or(read_on IS NOT NULL OR answer IS NOT NULL) AS ever_read
  FROM journey GROUP BY user_id
), cohort AS (
  SELECT f.joined, c.adopted_on, g.first_checked_in, j.first_departed, j.first_read, j.ever_read,
    EXISTS (SELECT 1 FROM starentry s WHERE s.user_id = f.user_id
            AND s.amount < 0 AND s.reference LIKE 'shop/%') AS redeemed,
    f.joined + 1 < first_open_day AS eligible_d1,
    f.joined + 7 < first_open_day AS eligible_d7,
    EXISTS (SELECT 1 FROM personalvisit v WHERE v.user_id = f.user_id AND v.day = f.joined + 1) AS d1,
    EXISTS (SELECT 1 FROM personalvisit v WHERE v.user_id = f.user_id AND v.day = f.joined + 7) AS d7
  FROM first_visit f CROSS JOIN calendar
  LEFT JOIN companion c ON c.user_id = f.user_id
  LEFT JOIN goals g ON g.user_id = f.user_id
  LEFT JOIN trips j ON j.user_id = f.user_id
)
SELECT joined, count(*) AS visitors,
       count(adopted_on) AS adopters,
       count(first_checked_in) AS first_goal,
       count(*) FILTER (WHERE ever_read) AS first_story,
       count(*) FILTER (WHERE redeemed) AS first_exchange,
       count(*) FILTER (WHERE eligible_d1) AS eligible_d1,
       count(*) FILTER (WHERE eligible_d1 AND d1) AS returned_d1,
       count(*) FILTER (WHERE eligible_d7) AS eligible_d7,
       count(*) FILTER (WHERE eligible_d7 AND d7) AS returned_d7,
       count(*) FILTER (WHERE adopted_on < joined) AS prior_adopters,
       count(*) FILTER (WHERE adopted_on = joined) AS day0_adopted,
       count(*) FILTER (WHERE adopted_on = joined AND first_checked_in = joined) AS day0_checked_in,
       count(*) FILTER (WHERE adopted_on = joined AND first_departed = joined) AS day0_departed,
       count(*) FILTER (WHERE adopted_on = joined AND first_read = joined) AS day0_read
FROM cohort GROUP BY joined ORDER BY joined DESC;

