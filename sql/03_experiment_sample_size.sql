-- First eligible mobile exposure per anonymous user within the analysis window.
WITH events AS (
    SELECT
        event_timestamp,
        event_name,
        user_pseudo_id,
        device.category AS device_category,
        items,
        (
            SELECT value.int_value
            FROM UNNEST(event_params)
            WHERE key = 'ga_session_id'
        ) AS session_id
    FROM `ga4dataform-demo-public.analytics_770000002.events_*`
    WHERE _TABLE_SUFFIX BETWEEN '20261115' AND '20261212'
        AND event_name IN ('view_item', 'add_to_cart')
),
first_mobile_view AS (
    SELECT
        user_pseudo_id,
        session_id,
        event_timestamp AS first_view_time,
        items[SAFE_OFFSET(0)].item_id AS item_id
    FROM events
    WHERE event_name = 'view_item'
        AND device_category = 'mobile'
        AND items[SAFE_OFFSET(0)].item_name = 'Five extra seats'
        AND user_pseudo_id IS NOT NULL AND session_id IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY user_pseudo_id
        ORDER BY event_timestamp, session_id, device_category,
            items[SAFE_OFFSET(0)].item_name, items[SAFE_OFFSET(0)].item_id
    ) = 1
),
user_outcomes AS (
    SELECT
        v.user_pseudo_id,
        COUNTIF(cart_item.item_id IS NOT NULL) > 0 AS added_same_item
    FROM first_mobile_view AS v
    LEFT JOIN events AS c
        ON v.user_pseudo_id = c.user_pseudo_id
        AND v.session_id = c.session_id
        AND c.event_name = 'add_to_cart'
        AND c.event_timestamp > v.first_view_time
    LEFT JOIN UNNEST(c.items) AS cart_item ON cart_item.item_id = v.item_id
    WHERE NULLIF(v.item_id, '') IS NOT NULL
    GROUP BY v.user_pseudo_id
),
baseline AS (
    SELECT
        COUNT(*) AS eligible_users,
        COUNTIF(added_same_item) AS users_who_added_same_item,
        SAFE_DIVIDE(COUNTIF(added_same_item), COUNT(*)) AS p0
    FROM user_outcomes
),
assumptions AS (
    -- 1:1 allocation, two-sided alpha = 0.05, power = 80%, +3 percentage points.
    SELECT
        *,
        0.03 AS mde,
        p0 + 0.03 AS p1,
        p0 + 0.015 AS p_bar,
        1.959963984540054 AS z_alpha,
        0.8416212335729143 AS z_power
    FROM baseline
),
sample_size AS (
    SELECT
        *,
        CAST(CEIL(POW(
            z_alpha * SQRT(2 * p_bar * (1 - p_bar))
            + z_power * SQRT(p0 * (1 - p0) + p1 * (1 - p1)),
            2
        ) / POW(mde, 2)) AS INT64) AS users_per_group
    FROM assumptions
)
SELECT
    eligible_users,
    users_who_added_same_item,
    ROUND(100 * p0, 2) AS baseline_pct,
    ROUND(100 * p1, 2) AS target_pct,
    users_per_group,
    2 * users_per_group AS total_users
FROM sample_size;
