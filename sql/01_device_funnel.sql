-- Count only steps reached in order within the same session.
WITH events AS (
    SELECT
        event_timestamp,
        event_name,
        user_pseudo_id,
        device.category AS device_category,
        (
            SELECT value.int_value
            FROM UNNEST(event_params)
            WHERE key = 'ga_session_id'
        ) AS session_id
    FROM `ga4dataform-demo-public.analytics_770000002.events_*`
    WHERE _TABLE_SUFFIX BETWEEN '20261115' AND '20261212'
        AND event_name IN ('view_item', 'add_to_cart', 'begin_checkout', 'purchase')
),
events_with_first_view AS (
    SELECT
        *,
        MIN(IF(event_name = 'view_item', event_timestamp, NULL)) OVER (
            PARTITION BY user_pseudo_id, session_id
        ) AS first_view
    FROM events
    WHERE user_pseudo_id IS NOT NULL AND session_id IS NOT NULL
),
events_with_first_cart AS (
    SELECT
        *,
        MIN(IF(
            event_name = 'add_to_cart' AND event_timestamp > first_view,
            event_timestamp,
            NULL
        )) OVER (PARTITION BY user_pseudo_id, session_id) AS first_cart_after_view
    FROM events_with_first_view
    WHERE first_view IS NOT NULL
),
session_steps AS (
    SELECT
        user_pseudo_id,
        session_id,
        ARRAY_AGG(
            STRUCT(device_category)
            ORDER BY IF(event_name = 'view_item', 0, 1), event_timestamp, device_category
            LIMIT 1
        )[OFFSET(0)].device_category AS device_category,
        MIN(first_cart_after_view) AS first_cart_after_view,
        MIN(IF(
            event_name = 'begin_checkout' AND event_timestamp > first_cart_after_view,
            event_timestamp,
            NULL
        )) AS first_checkout_after_cart,
        MAX(IF(event_name = 'purchase', event_timestamp, NULL)) AS last_purchase
    FROM events_with_first_cart
    GROUP BY user_pseudo_id, session_id
),
funnel AS (
    SELECT
        device_category,
        COUNT(*) AS views,
        COUNTIF(first_cart_after_view IS NOT NULL) AS carts,
        COUNTIF(first_checkout_after_cart IS NOT NULL) AS checkouts,
        COUNTIF(last_purchase > first_checkout_after_cart) AS purchases
    FROM session_steps
    WHERE device_category IN ('mobile', 'desktop')
    GROUP BY device_category
)
SELECT
    device_category,
    step,
    transition,
    start_sessions,
    end_sessions,
    ROUND(100 * SAFE_DIVIDE(start_sessions - end_sessions, start_sessions), 2)
        AS dropoff_rate_pct
FROM funnel
CROSS JOIN UNNEST([
    STRUCT(1 AS step, '상품 조회 → 장바구니 추가' AS transition,
        views AS start_sessions, carts AS end_sessions),
    STRUCT(2 AS step, '장바구니 추가 → 결제 시작' AS transition,
        carts AS start_sessions, checkouts AS end_sessions),
    STRUCT(3 AS step, '결제 시작 → 구매' AS transition,
        checkouts AS start_sessions, purchases AS end_sessions)
])
ORDER BY step, device_category;
