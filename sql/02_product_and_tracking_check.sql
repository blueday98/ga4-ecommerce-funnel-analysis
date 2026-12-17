-- Compare cart continuation for the three highest-priority first-view products.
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
first_views AS (
    SELECT
        user_pseudo_id,
        session_id,
        event_timestamp AS first_view_time,
        device_category,
        items[SAFE_OFFSET(0)].item_id AS item_id,
        items[SAFE_OFFSET(0)].item_name AS product
    FROM events
    WHERE event_name = 'view_item'
        AND user_pseudo_id IS NOT NULL AND session_id IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY user_pseudo_id, session_id
        ORDER BY event_timestamp, session_id, device_category,
            items[SAFE_OFFSET(0)].item_name, items[SAFE_OFFSET(0)].item_id
    ) = 1
),
cart_events AS (
    SELECT
        user_pseudo_id,
        session_id,
        event_timestamp,
        ARRAY(SELECT item_id FROM UNNEST(items) WHERE NULLIF(item_id, '') IS NOT NULL)
            AS cart_item_ids,
        COALESCE(ARRAY_LENGTH(items), 0) = 0
            OR EXISTS (SELECT 1 FROM UNNEST(items) WHERE NULLIF(item_id, '') IS NULL)
            AS has_missing_item_id
    FROM events
    WHERE event_name = 'add_to_cart'
),
session_outcomes AS (
    SELECT
        v.user_pseudo_id,
        v.session_id,
        v.product,
        v.device_category,
        COUNT(c.event_timestamp) AS cart_events,
        COUNTIF(c.has_missing_item_id) AS cart_events_with_missing_item_id,
        COUNTIF(v.item_id IN UNNEST(IFNULL(c.cart_item_ids, ARRAY<STRING>[]))) > 0
            AS added_same_item
    FROM first_views AS v
    LEFT JOIN cart_events AS c
        ON v.user_pseudo_id = c.user_pseudo_id
        AND v.session_id = c.session_id
        AND c.event_timestamp > v.first_view_time
    WHERE v.product IN ('Five extra seats', 'Consent mode add-on', 'Business plan')
        AND v.device_category IN ('mobile', 'desktop')
        AND NULLIF(v.item_id, '') IS NOT NULL
    GROUP BY v.user_pseudo_id, v.session_id, v.product, v.device_category
)
SELECT
    product,
    device_category,
    COUNT(*) AS view_sessions,
    ROUND(100 * SAFE_DIVIDE(COUNTIF(cart_events = 0), COUNT(*)), 2)
        AS any_item_dropoff_pct,
    ROUND(100 * SAFE_DIVIDE(COUNTIF(NOT added_same_item), COUNT(*)), 2)
        AS same_item_dropoff_pct,
    SUM(cart_events) AS cart_events,
    SUM(cart_events_with_missing_item_id) AS cart_events_with_missing_item_id,
    ROUND(100 * SAFE_DIVIDE(SUM(cart_events_with_missing_item_id), SUM(cart_events)), 2)
        AS missing_item_id_pct
FROM session_outcomes
GROUP BY product, device_category
ORDER BY product, device_category;
