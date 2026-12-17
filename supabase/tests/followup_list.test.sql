-- Tests for Azm Desk N2b + D2a (pgTAP, migrations 0042 and 0046): private.desk_followup and
-- public.followup_list (the owner's follow-up lists on the web, `inactive` included).
-- Run: supabase test db   (docs/designs/renewals_followup.md 6.1, 6.3, 7, 8)
-- The rows and the expected lists come from supabase/tests/fixtures/followup_cases.json
-- and debt_cases.json (embedded below; dashboard/test/followup-fixture.test.ts fails if
-- the copies differ), the same files the desk's desksync/followup.ts is tested on.
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: owner (01), captain with desk_reports (02), captain with the four training
--           permissions only (03), trainee (04); gym G2: owner (05), no desk data;
--           gym G3: owner (06), 520 members who owe money (the 500 cap).
insert into auth.users (id, email, is_anonymous) values
  ('a1000000-0000-4000-8000-000000000001', 'fu-owner@example.test', false),
  ('a1000000-0000-4000-8000-000000000002', 'fu-captain@example.test', false),
  ('a1000000-0000-4000-8000-000000000003', 'fu-captain-plain@example.test', false),
  ('a1000000-0000-4000-8000-000000000004', 'fu-trainee@example.test', false),
  ('a1000000-0000-4000-8000-000000000005', 'fu-other-owner@example.test', false),
  ('a1000000-0000-4000-8000-000000000006', 'fu-cap-owner@example.test', false);
insert into public.gyms (id, name, is_demo) values
  ('d1000000-0000-4000-8000-000000000001', 'Followup Gym One', false),
  ('d1000000-0000-4000-8000-000000000002', 'Followup Gym Two', false),
  ('d1000000-0000-4000-8000-000000000003', 'Followup Gym Three', false);
insert into public.people (id, auth_user_id, display_name)
select ('c1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('a1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Person ' || n
  from generate_series(1, 6) as n;
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e1000000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'Owner', 'owner', 'active', now()),
  ('e1000000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000002', 'Captain Reports', 'captain', 'active', now()),
  ('e1000000-0000-4000-8000-000000000003', 'd1000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000003', 'Captain Plain', 'captain', 'active', now()),
  ('e1000000-0000-4000-8000-000000000004', 'd1000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000004', 'Trainee', 'trainee', 'active', now()),
  ('e1000000-0000-4000-8000-000000000005', 'd1000000-0000-4000-8000-000000000002', 'c1000000-0000-4000-8000-000000000005', 'Other owner', 'owner', 'active', now()),
  ('e1000000-0000-4000-8000-000000000006', 'd1000000-0000-4000-8000-000000000003', 'c1000000-0000-4000-8000-000000000006', 'Cap owner', 'owner', 'active', now());
update public.memberships set staff_permissions = array['desk_reports'] where id = 'e1000000-0000-4000-8000-000000000002';
update public.memberships set staff_permissions = array['templates_exercises', 'members_view'] where id = 'e1000000-0000-4000-8000-000000000003';

insert into public.gym_desks (id, gym_id, device_name, key_hash, status, last_seen_at) values
  ('f1000000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000001', 'Reception PC', repeat('a', 64), 'active', now() - interval '5 minutes'),
  ('f1000000-0000-4000-8000-000000000003', 'd1000000-0000-4000-8000-000000000003', 'Reception PC', repeat('b', 64), 'active', now());

create temp sequence sq;
create temp table fxf (j jsonb);
create temp table fxd (j jsonb);
create temp table rep (k text primary key, v jsonb);
grant all on fxf, fxd, rep to authenticated, anon;
insert into fxf values ($fixture$
{
 "today": "2026-12-14",
 "cases": [
  {
   "name": "ends_today",
   "why": "ends today is the first day of the window",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-15",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [
     "c1"
    ],
    "expired": []
   }
  },
  {
   "name": "ends_in_6_days",
   "why": "today + 6 is the last day of the window",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-21",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [
     "c1"
    ],
    "expired": []
   }
  },
  {
   "name": "ends_in_7_days",
   "why": "today + 7 is outside",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-22",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "ended_yesterday",
   "why": "ended yesterday is in the expired list",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-14",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": [
     {
      "customer_id": "c1",
      "ended": "2026-12-13"
     }
    ]
   }
  },
  {
   "name": "ended_30_days_ago",
   "why": "today - 30 is the first day of the expired window",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-10-16",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": [
     {
      "customer_id": "c1",
      "ended": "2026-11-14"
     }
    ]
   }
  },
  {
   "name": "ended_31_days_ago",
   "why": "today - 31 is outside",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-10-15",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "early_renewal_not_started",
   "why": "a not_started subscription renews the current one: in neither list",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-12-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "used_up_pack_ending_later",
   "why": "a no_sessions pack is never a renewal, whatever its dates: still ending",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-11-20",
     "pkg_days": 60,
     "pkg_sessions": 2,
     "agreed_price": 50000
    }
   ],
   "check_ins": [
    {
     "id": "k1",
     "customer_id": "c1",
     "subscription_id": "s2",
     "business_date": "2026-12-01",
     "result": "ok",
     "voided": false
    },
    {
     "id": "k2",
     "customer_id": "c1",
     "subscription_id": "s2",
     "business_date": "2026-12-02",
     "result": "ok",
     "voided": false
    }
   ],
   "expect": {
    "expiring": [
     "c1"
    ],
    "expired": []
   }
  },
  {
   "name": "frozen_second_subscription",
   "why": "a frozen second subscription renews the current one",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000,
     "events": [
      {
       "kind": "frozen",
       "on_date": "2026-12-10"
      }
     ]
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "frozen_current_only",
   "why": "a customer whose only cover is frozen is not ending, and not ended",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000,
     "events": [
      {
       "kind": "frozen",
       "on_date": "2026-12-12"
      }
     ]
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "two_overlapping_active_later_end",
   "why": "the second active ends later: it renews the first",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-11-26",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "two_overlapping_active_same_end",
   "why": "two active subscriptions ending the same day: nobody renewed",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 10000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [
     "c1"
    ],
    "expired": []
   }
  },
  {
   "name": "no_sessions_last_visit_30_days_ago",
   "why": "a used-up pack ended on the day of its last session (today - 30)",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 90,
     "pkg_sessions": 2,
     "agreed_price": 50000
    }
   ],
   "check_ins": [
    {
     "id": "k1",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-11-10",
     "result": "ok",
     "voided": false
    },
    {
     "id": "k2",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-11-14",
     "result": "ok",
     "voided": false
    }
   ],
   "expect": {
    "expiring": [],
    "expired": [
     {
      "customer_id": "c1",
      "ended": "2026-11-14"
     }
    ]
   }
  },
  {
   "name": "no_sessions_last_visit_31_days_ago",
   "why": "one day older is outside",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 90,
     "pkg_sessions": 2,
     "agreed_price": 50000
    }
   ],
   "check_ins": [
    {
     "id": "k1",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-11-10",
     "result": "ok",
     "voided": false
    },
    {
     "id": "k2",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-11-13",
     "result": "ok",
     "voided": false
    }
   ],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "no_sessions_used_today",
   "why": "the last session was used today: in no list until tomorrow",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 90,
     "pkg_sessions": 2,
     "agreed_price": 50000
    }
   ],
   "check_ins": [
    {
     "id": "k1",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-12-10",
     "result": "ok",
     "voided": false
    },
    {
     "id": "k2",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-12-14",
     "result": "ok",
     "voided": false
    }
   ],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "no_sessions_voided_check_in",
   "why": "a voided check-in does not count as a session or as the last visit",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 90,
     "pkg_sessions": 2,
     "agreed_price": 50000
    }
   ],
   "check_ins": [
    {
     "id": "k1",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-12-01",
     "result": "ok",
     "voided": false
    },
    {
     "id": "k2",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-12-02",
     "result": "ok",
     "voided": false
    },
    {
     "id": "k3",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-12-12",
     "result": "ok",
     "voided": true
    }
   ],
   "expect": {
    "expiring": [],
    "expired": [
     {
      "customer_id": "c1",
      "ended": "2026-12-02"
     }
    ]
   }
  },
  {
   "name": "real_last_day_of_cover",
   "why": "a short plan started after a long one: the end of the long one is the last day of cover",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-10-01",
     "pkg_days": 60,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-11-05",
     "pkg_days": 7,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": [
     {
      "customer_id": "c1",
      "ended": "2026-11-29"
     }
    ]
   }
  },
  {
   "name": "archived_customer",
   "why": "archived customers are in neither list",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": true,
     "anonymized": false
    },
    {
     "id": "c2",
     "name": "C2",
     "archived": true,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c2",
     "start_date": "2026-11-14",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "anonymized_customer",
   "why": "anonymized customers are in neither list",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": true
    },
    {
     "id": "c2",
     "name": "C2",
     "archived": false,
     "anonymized": true
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c2",
     "start_date": "2026-11-14",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "voided_only_subscription",
   "why": "a voided subscription is not live",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000,
     "events": [
      {
       "kind": "voided",
       "on_date": "2026-11-18"
      }
     ]
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "voided_new_one_keeps_the_old_ending",
   "why": "a voided renewal does not renew",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-12-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000,
     "events": [
      {
       "kind": "voided",
       "on_date": "2026-12-14"
      }
     ]
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [
     "c1"
    ],
    "expired": []
   }
  },
  {
   "name": "extended_into_next_week",
   "why": "an extension moves the end date (12-12 + 5 = 12-17)",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-13",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000,
     "events": [
      {
       "kind": "extended",
       "on_date": "2026-12-01",
       "days": 5
      }
     ]
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [
     "c1"
    ],
    "expired": []
   }
  },
  {
   "name": "closed_freeze_moves_the_end",
   "why": "a closed freeze of 3 days moves the end (12-19 + 3 = 12-22): outside",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-20",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000,
     "events": [
      {
       "kind": "frozen",
       "on_date": "2026-12-01"
      },
      {
       "kind": "unfrozen",
       "on_date": "2026-12-04"
      }
     ]
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "active_far_and_old_expired",
   "why": "a customer covered by a long active subscription is in no list",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-09-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "expired_then_renewed_not_started",
   "why": "a member who bought the next one is not 'ended, not renewed'",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-10",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-12-20",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": []
   }
  },
  {
   "name": "two_customers_sorting",
   "why": "expiring is sorted by end date then name; expired newest end first then name",
   "customers": [
    {
     "id": "c1",
     "name": "Bola",
     "archived": false,
     "anonymized": false
    },
    {
     "id": "c2",
     "name": "Adel",
     "archived": false,
     "anonymized": false
    },
    {
     "id": "c3",
     "name": "Cara",
     "archived": false,
     "anonymized": false
    },
    {
     "id": "c4",
     "name": "Dina",
     "archived": false,
     "anonymized": false
    },
    {
     "id": "c5",
     "name": "Eman",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-19",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c2",
     "start_date": "2026-11-19",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s3",
     "customer_id": "c3",
     "start_date": "2026-11-17",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s4",
     "customer_id": "c4",
     "start_date": "2026-11-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s5",
     "customer_id": "c5",
     "start_date": "2026-11-03",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [
     "c3",
     "c2",
     "c1"
    ],
    "expired": [
     {
      "customer_id": "c5",
      "ended": "2026-12-02"
     },
     {
      "customer_id": "c4",
      "ended": "2026-11-30"
     }
    ]
   }
  },
  {
   "name": "inactive_never_visited_9_days",
   "why": "never visited, started 9 days ago: not yet",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-05",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": [],
    "inactive": []
   }
  },
  {
   "name": "inactive_never_visited_10_days",
   "why": "never visited, started 10 days ago: in, days counted from the start",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-04",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": [],
    "inactive": [
     {
      "customer_id": "c1",
      "days": 10
     }
    ]
   }
  },
  {
   "name": "inactive_last_visit_9_days_ago",
   "why": "last visit 9 days ago: out",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [
    {
     "id": "k1",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-12-05",
     "result": "ok",
     "voided": false
    }
   ],
   "expect": {
    "expiring": [],
    "expired": [],
    "inactive": []
   }
  },
  {
   "name": "inactive_last_visit_10_days_ago",
   "why": "last visit 10 days ago: in, 10",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [
    {
     "id": "k1",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-12-04",
     "result": "ok",
     "voided": false
    }
   ],
   "expect": {
    "expiring": [],
    "expired": [],
    "inactive": [
     {
      "customer_id": "c1",
      "days": 10
     }
    ]
   }
  },
  {
   "name": "inactive_last_visit_11_days_ago",
   "why": "last visit 11 days ago: in, 11",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [
    {
     "id": "k1",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-12-03",
     "result": "ok",
     "voided": false
    }
   ],
   "expect": {
    "expiring": [],
    "expired": [],
    "inactive": [
     {
      "customer_id": "c1",
      "days": 11
     }
    ]
   }
  },
  {
   "name": "inactive_visit_before_renewal",
   "why": "a visit before the renewal (which started 12 days ago) does not count: days from the start of the running subscription",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-10-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-12-02",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [
    {
     "id": "k1",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-11-20",
     "result": "ok",
     "voided": false
    }
   ],
   "expect": {
    "expiring": [],
    "expired": [],
    "inactive": [
     {
      "customer_id": "c1",
      "days": 12
     }
    ]
   }
  },
  {
   "name": "inactive_frozen",
   "why": "a frozen subscription is not running: out",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000,
     "events": [
      {
       "kind": "frozen",
       "on_date": "2026-11-20"
      }
     ]
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": [],
    "inactive": []
   }
  },
  {
   "name": "inactive_ending_soon_is_in_expiring_only",
   "why": "a member in the ending list is left out of this one",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-21",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [
     "c1"
    ],
    "expired": [],
    "inactive": []
   }
  },
  {
   "name": "inactive_voided_and_refused_check_ins",
   "why": "a voided check-in and a refused one do not count: the real visit was 15 days ago",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [
    {
     "id": "k1",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-11-29",
     "result": "ok",
     "voided": false
    },
    {
     "id": "k2",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-12-12",
     "result": "ok",
     "voided": true
    },
    {
     "id": "k3",
     "customer_id": "c1",
     "subscription_id": "s1",
     "business_date": "2026-12-12",
     "result": "expired",
     "voided": false
    }
   ],
   "expect": {
    "expiring": [],
    "expired": [],
    "inactive": [
     {
      "customer_id": "c1",
      "days": 15
     }
    ]
   }
  },
  {
   "name": "inactive_archived_customer",
   "why": "an archived member is out",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": true,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": [],
    "inactive": []
   }
  },
  {
   "name": "inactive_two_active_the_one_ending_first",
   "why": "two active subscriptions: the one ending first is the running one (it started 4 days ago: out)",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-10",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 90,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "check_ins": [],
   "expect": {
    "expiring": [],
    "expired": [],
    "inactive": []
   }
  }
 ]
}
$fixture$::jsonb);
insert into fxd values ($fixture$
{
 "today": "2026-12-14",
 "cases": [
  {
   "name": "unpaid_subscription",
   "why": "nothing paid",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "sales": [],
   "payments": [],
   "expect": {
    "debt": [
     {
      "customer_id": "c1",
      "debt": 50000
     }
    ]
   }
  },
  {
   "name": "part_paid",
   "why": "a part payment",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "sales": [],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 20000,
     "subscription_id": "s1",
     "sale_id": null,
     "refund_of": null
    }
   ],
   "expect": {
    "debt": [
     {
      "customer_id": "c1",
      "debt": 30000
     }
    ]
   }
  },
  {
   "name": "paid_in_full",
   "why": "paid in full: not in the list",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "sales": [],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 50000,
     "subscription_id": "s1",
     "sale_id": null,
     "refund_of": null
    }
   ],
   "expect": {
    "debt": []
   }
  },
  {
   "name": "payment_without_customer_id",
   "why": "a payment with no customer id belongs to the customer of its subscription",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "sales": [],
   "payments": [
    {
     "id": "p1",
     "customer_id": null,
     "kind": "payment",
     "amount": 50000,
     "subscription_id": "s1",
     "sale_id": null,
     "refund_of": null
    }
   ],
   "expect": {
    "debt": []
   }
  },
  {
   "name": "payment_with_another_customer_id",
   "why": "the payment's own customer_id is ignored: it pays c1's subscription, c2 owes nothing",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    },
    {
     "id": "c2",
     "name": "C2",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "sales": [],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c2",
     "kind": "payment",
     "amount": 50000,
     "subscription_id": "s1",
     "sale_id": null,
     "refund_of": null
    }
   ],
   "expect": {
    "debt": []
   }
  },
  {
   "name": "payment_with_no_target",
   "why": "a payment for neither a subscription nor a sale is not counted",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "sales": [],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 50000,
     "subscription_id": null,
     "sale_id": null,
     "refund_of": null
    }
   ],
   "expect": {
    "debt": [
     {
      "customer_id": "c1",
      "debt": 50000
     }
    ]
   }
  },
  {
   "name": "credit_sale_and_collection",
   "why": "a credit sale of 10000 and a collection of 4000",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [],
   "sales": [
    {
     "id": "a1",
     "customer_id": "c1",
     "kind": "sale",
     "void_of": null,
     "on_credit": 1,
     "total": 10000
    }
   ],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 4000,
     "subscription_id": null,
     "sale_id": "a1",
     "refund_of": null
    }
   ],
   "expect": {
    "debt": [
     {
      "customer_id": "c1",
      "debt": 6000
     }
    ]
   }
  },
  {
   "name": "credit_sale_collected_by_another_customer_id",
   "why": "the collection belongs to the customer of the sale",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    },
    {
     "id": "c2",
     "name": "C2",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [],
   "sales": [
    {
     "id": "a1",
     "customer_id": "c1",
     "kind": "sale",
     "void_of": null,
     "on_credit": 1,
     "total": 10000
    }
   ],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c2",
     "kind": "payment",
     "amount": 4000,
     "subscription_id": null,
     "sale_id": "a1",
     "refund_of": null
    }
   ],
   "expect": {
    "debt": [
     {
      "customer_id": "c1",
      "debt": 6000
     }
    ]
   }
  },
  {
   "name": "cash_sale_payment_is_not_debt",
   "why": "a cash sale and its payment are not debt",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [],
   "sales": [
    {
     "id": "a1",
     "customer_id": "c1",
     "kind": "sale",
     "void_of": null,
     "on_credit": 0,
     "total": 10000
    }
   ],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 10000,
     "subscription_id": null,
     "sale_id": "a1",
     "refund_of": null
    }
   ],
   "expect": {
    "debt": []
   }
  },
  {
   "name": "voided_credit_sale",
   "why": "a voided credit sale is not owed, and its collections are not counted",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [],
   "sales": [
    {
     "id": "a1",
     "customer_id": "c1",
     "kind": "sale",
     "void_of": null,
     "on_credit": 1,
     "total": 10000
    },
    {
     "id": "a2",
     "customer_id": "c1",
     "kind": "sale_void",
     "void_of": "a1",
     "on_credit": 1,
     "total": 0
    }
   ],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 4000,
     "subscription_id": null,
     "sale_id": "a1",
     "refund_of": null
    }
   ],
   "expect": {
    "debt": []
   }
  },
  {
   "name": "voided_subscription",
   "why": "a voided subscription is not owed, and its payments are not counted",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000,
     "events": [
      {
       "kind": "voided",
       "on_date": "2026-12-02"
      }
     ]
    }
   ],
   "sales": [],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 50000,
     "subscription_id": "s1",
     "sale_id": null,
     "refund_of": null
    }
   ],
   "expect": {
    "debt": []
   }
  },
  {
   "name": "refund_on_a_subscription",
   "why": "a refund allocated to the subscription puts the money back to owed",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "sales": [],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 50000,
     "subscription_id": "s1",
     "sale_id": null,
     "refund_of": null
    },
    {
     "id": "p2",
     "customer_id": "c1",
     "kind": "refund",
     "amount": 20000,
     "subscription_id": "s1",
     "sale_id": null,
     "refund_of": "p1"
    }
   ],
   "expect": {
    "debt": [
     {
      "customer_id": "c1",
      "debt": 20000
     }
    ]
   }
  },
  {
   "name": "overpaid",
   "why": "paid ahead: not in the list",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    }
   ],
   "sales": [],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 50000,
     "subscription_id": "s1",
     "sale_id": null,
     "refund_of": null
    },
    {
     "id": "p2",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 1000,
     "subscription_id": "s1",
     "sale_id": null,
     "refund_of": null
    }
   ],
   "expect": {
    "debt": []
   }
  },
  {
   "name": "archived_and_anonymized_owe",
   "why": "archived and anonymized customers are counted (the count equals report_today.debts.customers)",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": true,
     "anonymized": false
    },
    {
     "id": "c2",
     "name": "C2",
     "archived": false,
     "anonymized": true
    },
    {
     "id": "c3",
     "name": "C3",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c2",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 70000
    },
    {
     "id": "s3",
     "customer_id": "c3",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 10000
    }
   ],
   "sales": [],
   "payments": [],
   "expect": {
    "debt": [
     {
      "customer_id": "c2",
      "debt": 70000
     },
     {
      "customer_id": "c1",
      "debt": 50000
     },
     {
      "customer_id": "c3",
      "debt": 10000
     }
    ]
   }
  },
  {
   "name": "two_subscriptions_one_payment",
   "why": "a debt adds up over the live subscriptions",
   "customers": [
    {
     "id": "c1",
     "name": "C1",
     "archived": false,
     "anonymized": false
    }
   ],
   "subscriptions": [
    {
     "id": "s1",
     "customer_id": "c1",
     "start_date": "2026-11-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 50000
    },
    {
     "id": "s2",
     "customer_id": "c1",
     "start_date": "2026-12-01",
     "pkg_days": 30,
     "pkg_sessions": null,
     "agreed_price": 20000
    }
   ],
   "sales": [],
   "payments": [
    {
     "id": "p1",
     "customer_id": "c1",
     "kind": "payment",
     "amount": 30000,
     "subscription_id": "s1",
     "sale_id": null,
     "refund_of": null
    }
   ],
   "expect": {
    "debt": [
     {
      "customer_id": "c1",
      "debt": 40000
     }
    ]
   }
  }
 ]
}
$fixture$::jsonb);

-- The shared cases, one gym: every id carries the case's prefix (f01., d01., ...).
create temp table cases as
select 'f' || lpad(o::text, 2, '0') || '.' as pre, o::int as ord, 'followup' as kind, c, (select (j->>'today')::date from fxf) as today
  from fxf, jsonb_array_elements(j->'cases') with ordinality as t (c, o)
union all
select 'd' || lpad(o::text, 2, '0') || '.', 100 + o::int, 'debt', c, (select (j->>'today')::date from fxd)
  from fxd, jsonb_array_elements(j->'cases') with ordinality as t (c, o);
grant all on cases to authenticated, anon;

insert into public.desk_settings (id, created_at, staff_id, tx_id, time_zone, discount_limit_pct, cash_diff_alert, receipt_header, wa_templates, updated_at, gym_id, desk_id, server_seq)
values ('gym', 1, 'st1', 'tx-fu-set', 'Africa/Cairo', 10, 500, '',
        ('{"expiring": "Hi {name}", "debt": "' || repeat('x', 1500) || '", "expired": 42, "inactive": "Miss you {name}", "other": "kept out"}')::jsonb, 1, 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq'));
insert into public.desk_desk_staff (id, created_at, staff_id, tx_id, name, role, permissions, active, updated_at, gym_id, desk_id, server_seq) values
  ('st1', 1, 'st1', 'tx-fu-st1', 'Mona', 'owner', '[]', 1, 1, 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')),
  ('st2', 1, 'st1', 'tx-fu-st2', 'Sara <b>', 'staff', '[]', 1, 1, 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq'));
insert into public.desk_packages (id, created_at, staff_id, tx_id, name, days, sessions, list_price, "private", active, updated_at, gym_id, desk_id, server_seq)
values ('pkg', 1, 'st1', 'tx-fu-pkg', 'Pkg', 30, null, 100, 0, 1, 1, 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq'));
insert into public.desk_products (id, created_at, staff_id, tx_id, name, price, active, updated_at, gym_id, desk_id, server_seq)
values ('prod', 1, 'st1', 'tx-fu-prod', 'P', 1, 1, 1, 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq'));

insert into public.desk_customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, archived_at, anonymized_at, updated_at, gym_id, desk_id, server_seq)
select k.pre || (cu->>'id'), 1, 'st1', 'tx-c-' || k.pre || (cu->>'id'), cu->>'name', '01012345678', 'bc-' || k.pre || (cu->>'id'), 'desk',
       case when (cu->>'archived')::boolean then 5 end, case when (cu->>'anonymized')::boolean then 5 end, 1,
       'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from cases k, jsonb_array_elements(k.c->'customers') as cu;
insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, pkg_sessions, start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
select k.pre || (s->>'id'), k.ord * 1000000 + so * 1000, 'st1', 'tx-s-' || k.pre || (s->>'id'), k.pre || (s->>'customer_id'), 'pkg', 'Pkg ' || (s->>'id'),
       (s->>'pkg_days')::bigint, (s->>'pkg_sessions')::bigint, (s->>'start_date')::date,
       (s->>'agreed_price')::bigint, 0, (s->>'agreed_price')::bigint, 'desk', 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from cases k, jsonb_array_elements(k.c->'subscriptions') with ordinality as t (s, so);
insert into public.desk_subscription_events (id, created_at, staff_id, tx_id, subscription_id, kind, on_date, days, gym_id, desk_id, server_seq)
select k.pre || (s->>'id') || '-e' || eo, k.ord * 1000000 + so * 1000 + eo, 'st1', 'tx-e-' || k.pre || (s->>'id') || '-' || eo, k.pre || (s->>'id'),
       e->>'kind', (e->>'on_date')::date, (e->>'days')::bigint, 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from cases k, jsonb_array_elements(k.c->'subscriptions') with ordinality as t (s, so),
       jsonb_array_elements(coalesce(s->'events', '[]'::jsonb)) with ordinality as u (e, eo);
insert into public.desk_check_ins (id, created_at, staff_id, tx_id, customer_id, subscription_id, "at", result, business_date, gym_id, desk_id, server_seq)
select k.pre || (ci->>'id'), k.ord * 1000000 + 900000 + o, 'st1', 'tx-k-' || k.pre || (ci->>'id'), k.pre || (ci->>'customer_id'),
       case when ci->>'subscription_id' is null then null else k.pre || (ci->>'subscription_id') end,
       k.ord * 1000000 + 900000 + o, ci->>'result', (ci->>'business_date')::date, 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from cases k, jsonb_array_elements(coalesce(k.c->'check_ins', '[]'::jsonb)) with ordinality as t (ci, o);
insert into public.desk_check_in_voids (id, created_at, staff_id, tx_id, check_in_id, reason, gym_id, desk_id, server_seq)
select k.pre || (ci->>'id') || '-v', 1, 'st1', 'tx-kv-' || k.pre || (ci->>'id'), k.pre || (ci->>'id'), 'x', 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from cases k, jsonb_array_elements(coalesce(k.c->'check_ins', '[]'::jsonb)) as ci
 where (ci->>'voided')::boolean;
insert into public.desk_sales (id, created_at, staff_id, tx_id, customer_id, kind, void_of, on_credit, business_date, gym_id, desk_id, server_seq)
select k.pre || (s->>'id'), 1, 'st1', 'tx-sa-' || k.pre || (s->>'id'),
       case when s->>'customer_id' is null then null else k.pre || (s->>'customer_id') end, s->>'kind',
       case when s->>'void_of' is null then null else k.pre || (s->>'void_of') end,
       (s->>'on_credit')::smallint, date '2026-12-01', 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from cases k, jsonb_array_elements(coalesce(k.c->'sales', '[]'::jsonb)) as s
 order by (s->>'void_of' is not null);
insert into public.desk_sale_lines (id, created_at, staff_id, tx_id, sale_id, product_id, qty, unit_price, discount, agreed_price, gym_id, desk_id, server_seq)
select k.pre || (s->>'id') || '-l', 1, 'st1', 'tx-sa-' || k.pre || (s->>'id'), k.pre || (s->>'id'), 'prod', 1,
       (s->>'total')::bigint, 0, (s->>'total')::bigint, 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from cases k, jsonb_array_elements(coalesce(k.c->'sales', '[]'::jsonb)) as s
 where s->>'kind' = 'sale';
insert into public.desk_payments (id, created_at, staff_id, tx_id, customer_id, kind, amount, method, subscription_id, sale_id, refund_of, business_date, source, gym_id, desk_id, server_seq)
select k.pre || (p->>'id'), 1, 'st1', 'tx-p-' || k.pre || (p->>'id'),
       case when p->>'customer_id' is null then null else k.pre || (p->>'customer_id') end,
       p->>'kind', (p->>'amount')::bigint, 'cash',
       case when p->>'subscription_id' is null then null else k.pre || (p->>'subscription_id') end,
       case when p->>'sale_id' is null then null else k.pre || (p->>'sale_id') end,
       case when p->>'refund_of' is null then null else k.pre || (p->>'refund_of') end,
       date '2026-12-02', 'desk', 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from cases k, jsonb_array_elements(coalesce(k.c->'payments', '[]'::jsonb)) as p
 order by (p->>'refund_of' is not null);

-- Rows relative to the real today (the gym clock is Africa/Cairo), for followup_list.
create temp table td (today date);
grant all on td to authenticated;
insert into td select (now() at time zone 'Africa/Cairo')::date;
insert into public.desk_customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, updated_at, gym_id, desk_id, server_seq)
select x.id, 1, 'st1', 'tx-' || x.id, x.name, x.phone, 'bc-' || x.id, 'desk', 1, 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from (values ('lc1', 'Live <script>', '01011112222'), ('lc2', '=Gone', '0020 100 333 4444'), ('lc3', 'Owes', null), ('lc4', 'Away Thirty', '01055556666'), ('lc5', 'Away Forty', '01077778888')) as x (id, name, phone);
insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
select x.id, 5000000000 + x.n, 'st1', 'tx-' || x.id, x.cust, 'pkg', x.pkg, 30, td.today + x.off, 100, 0, 100, 'desk', 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from td, (values ('ls1', 'lc1', 'Monthly', -28, 1), ('ls2', 'lc2', 'Old monthly', -45, 2), ('ls3', 'lc3', 'Late', -2, 3)) as x (id, cust, pkg, off, n);
-- Two members who stopped coming (D2a): running 90-day subscriptions that started 30 and 40 days ago, never visited.
insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
select x.id, 5000000000 + x.n, 'st1', 'tx-' || x.id, x.cust, 'pkg', x.pkg, 90, td.today + x.off, 100, 0, 100, 'desk', 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from td, (values ('ls4', 'lc4', 'Quarterly', -30, 4), ('ls5', 'lc5', 'Quarterly plus', -40, 5)) as x (id, cust, pkg, off, n);
insert into public.desk_payments (id, created_at, staff_id, tx_id, kind, amount, method, subscription_id, business_date, source, gym_id, desk_id, server_seq)
select x.id, 1, 'st1', 'tx-' || x.id, 'payment', 100, 'cash', x.sub, td.today, 'desk', 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from td, (values ('lp4', 'ls4'), ('lp5', 'ls5')) as x (id, sub);
insert into public.desk_payments (id, created_at, staff_id, tx_id, kind, amount, method, subscription_id, business_date, source, gym_id, desk_id, server_seq)
select 'lp1', 1, 'st1', 'tx-lp1', 'payment', 100, 'cash', 'ls1', td.today, 'desk', 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq') from td;
insert into public.desk_payments (id, created_at, staff_id, tx_id, kind, amount, method, subscription_id, business_date, source, gym_id, desk_id, server_seq)
select 'lp2', 1, 'st1', 'tx-lp2', 'payment', 100, 'cash', 'ls2', td.today, 'desk', 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq') from td;
-- Marks: an expiring one (whatsapp, Mona), a newer one by Sara for the same subscription (wins), a debt mark of today
-- for lc3 (counts), a debt mark 8 days old for a fixture customer (does not), and an expiring mark for ANOTHER subscription.
insert into public.desk_reminders (id, created_at, staff_id, tx_id, customer_id, list, subscription_id, channel, business_date, gym_id, desk_id, server_seq)
select x.id, x.at, x.staff, 'tx-' || x.id, x.cust, x.list, x.sub, x.channel, td.today + x.off, 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')
  from td, (values
    ('rm1', 1000, 'st1', 'lc1', 'expiring', 'ls1', 'whatsapp', -3),
    ('rm2', 2000, 'st2', 'lc1', 'expiring', 'ls1', 'other', -1),
    ('rm3', 3000, 'st1', 'lc3', 'debt', null, 'whatsapp', 0),
    ('rm4', 4000, 'st1', 'd01.c1', 'debt', null, 'whatsapp', -8),
    ('rm5', 5000, 'st1', 'lc2', 'expired', 'ls2', 'whatsapp', -2),
    ('rm6', 6000, 'st1', 'lc2', 'expiring', 'ls2', 'whatsapp', -2),
    -- inactive marks: 6 days old (counts), 7 days old (does not), and one of lc4 for another subscription of its own list name only
    ('rm7', 7000, 'st1', 'lc4', 'inactive', 'ls4', 'whatsapp', -6),
    ('rm8', 8000, 'st1', 'lc5', 'inactive', 'ls5', 'whatsapp', -7)) as x (id, at, staff, cust, list, sub, channel, off);

-- G3: 520 members who owe money (the 500-row cap).
insert into public.desk_packages (id, created_at, staff_id, tx_id, name, days, sessions, list_price, "private", active, updated_at, gym_id, desk_id, server_seq)
values ('pkg', 1, 'st1', 'tx-fu3-pkg', 'Pkg', 30, null, 100, 0, 1, 1, 'd1000000-0000-4000-8000-000000000003', 'f1000000-0000-4000-8000-000000000003', nextval('sq'));
insert into public.desk_customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, updated_at, gym_id, desk_id, server_seq)
select 'm' || n, 1, 'st1', 'tx-fu3-c' || n, 'Member ' || lpad(n::text, 4, '0'), '01099999999', 'bc-m' || n, 'desk', 1, 'd1000000-0000-4000-8000-000000000003', 'f1000000-0000-4000-8000-000000000003', nextval('sq')
  from generate_series(1, 520) as n;
insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
select 'ms' || n, 1, 'st1', 'tx-fu3-s' || n, 'm' || n, 'pkg', 'Pkg', 30, date '2026-06-01', 100 + n, 0, 100 + n, 'desk', 'd1000000-0000-4000-8000-000000000003', 'f1000000-0000-4000-8000-000000000003', nextval('sq')
  from generate_series(1, 520) as n;

-- the plan of a statement, as one text
create function pg_temp.plan(q text) returns text language plpgsql as $f$
declare r text; o text := '';
begin
  for r in execute 'explain ' || q loop o := o || r || E'\n'; end loop;
  return o;
end $f$;

-- The lists on the fixture's own date.
create temp table fu as select * from private.desk_followup('d1000000-0000-4000-8000-000000000001', date '2026-12-14');
grant all on fu to authenticated;

analyze public.desk_subscriptions, public.desk_subscription_events, public.desk_check_ins, public.desk_payments, public.desk_sale_lines, public.desk_sales, public.desk_reminders, public.desk_customers;

select plan(146);

-- Grants and shape ----------------------------------------------------------------------
select ok(not has_function_privilege('anon', 'public.followup_list(uuid,text)', 'execute'), 'anon cannot run followup_list');
select ok(has_function_privilege('authenticated', 'public.followup_list(uuid,text)', 'execute'), 'authenticated can run followup_list');
select ok(not has_function_privilege('anon', 'private.desk_followup(uuid,date,text)', 'execute'), 'anon cannot run desk_followup');
select ok(not has_function_privilege('authenticated', 'private.desk_followup(uuid,date,text)', 'execute'), 'authenticated cannot run desk_followup');
select ok(not has_function_privilege('service_role', 'private.desk_followup(uuid,date,text)', 'execute'), 'service_role cannot run desk_followup');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'followup_list'), 1, 'one followup_list');
select is((select p.prosecdef and p.provolatile = 's' from pg_proc p where p.oid = 'public.followup_list(uuid,text)'::regprocedure), true, 'followup_list is security definer and stable');
select is((select p.proconfig from pg_proc p where p.oid = 'public.followup_list(uuid,text)'::regprocedure), array['search_path=""'], 'followup_list pins search_path and sets no other option');
select is((select (not p.prosecdef) and p.provolatile = 's' and p.proconfig = array['search_path=""'] from pg_proc p where p.oid = 'private.desk_followup(uuid,date,text)'::regprocedure), true, 'desk_followup is stable, not a definer, and pins search_path');

-- The shared cases: the SQL gives the lists of followup_cases.json and debt_cases.json -------
select is(
  jsonb_build_object(
    'expiring', coalesce((select jsonb_agg(to_jsonb(substr(f.customer_id, length(k.pre) + 1)) order by f.seq)
                            from fu f where f.list = 'expiring' and starts_with(f.customer_id, k.pre)), '[]'::jsonb),
    'expired', coalesce((select jsonb_agg(jsonb_build_object('customer_id', substr(f.customer_id, length(k.pre) + 1), 'ended', f.end_date) order by f.seq)
                           from fu f where f.list = 'expired' and starts_with(f.customer_id, k.pre)), '[]'::jsonb))
  -- the `inactive` list (D2a) is checked for the cases that expect it
  || case when k.c->'expect' ? 'inactive' then jsonb_build_object(
    'inactive', coalesce((select jsonb_agg(jsonb_build_object('customer_id', substr(f.customer_id, length(k.pre) + 1), 'days', f.days) order by f.seq)
                            from fu f where f.list = 'inactive' and starts_with(f.customer_id, k.pre)), '[]'::jsonb)) else '{}'::jsonb end,
  k.c->'expect', 'followup case ' || (k.c->>'name'))
  from cases k where k.kind = 'followup' order by k.ord;
select is(
  jsonb_build_object(
    'debt', coalesce((select jsonb_agg(jsonb_build_object('customer_id', substr(f.customer_id, length(k.pre) + 1), 'debt', f.debt) order by f.seq)
                        from fu f where f.list = 'debt' and starts_with(f.customer_id, k.pre)), '[]'::jsonb)),
  k.c->'expect', 'debt case ' || (k.c->>'name'))
  from cases k where k.kind = 'debt' order by k.ord;

-- The same rule as the other server numbers -------------------------------------------------------
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a1000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
insert into rep select 'today', public.report_today('d1000000-0000-4000-8000-000000000001');
reset role;
reset request.jwt.claims;
select is((select (v->'debts'->>'customers')::int from rep where k = 'today'), (select count(*)::int from fu where list = 'debt'), 'the debt list has as many members as report_today.debts.customers');
select is((select (v->'debts'->>'total')::bigint from rep where k = 'today'), (select coalesce(sum(debt), 0)::bigint from fu where list = 'debt'), 'and the same total');
select ok((select coalesce(bool_and(f.end_date = private.desk_sub_end('d1000000-0000-4000-8000-000000000001', f.subscription_id)), true) from fu f where f.list = 'expiring'), 'an ending subscription has the end date of desk_sub_end');
select is((select jsonb_build_object('archived', f.archived, 'deleted', f.deleted, 'name', f.name) from fu f, cases k where k.c->>'name' = 'archived_and_anonymized_owe' and f.customer_id = k.pre || 'c1' and f.list = 'debt'),
          '{"archived": true, "deleted": false, "name": "C1"}'::jsonb, 'an archived member owing money is in the debt list, flagged archived');
select is((select jsonb_build_object('archived', f.archived, 'deleted', f.deleted, 'name', f.name, 'phone', f.phone) from fu f, cases k where k.c->>'name' = 'archived_and_anonymized_owe' and f.customer_id = k.pre || 'c2' and f.list = 'debt'),
          '{"archived": false, "deleted": true, "name": "", "phone": null}'::jsonb, 'an anonymized member owing money has no name and no phone');
select is((select count(*)::int from fu where list in ('expiring', 'expired') and (archived or deleted)), 0, 'archived and anonymized members are in neither the expiring nor the expired list');
select is(
  (select coalesce(jsonb_agg(to_jsonb(r) - 'seq' order by r.list, r.customer_id), '[]'::jsonb)
     from public.desk_customers c, lateral private.desk_followup('d1000000-0000-4000-8000-000000000001', date '2026-12-14', c.id) r where c.gym_id = 'd1000000-0000-4000-8000-000000000001'),
  (select coalesce(jsonb_agg(to_jsonb(f) - 'seq' order by f.list, f.customer_id), '[]'::jsonb) from fu f),
  'p_customer gives the same rows as the full run, customer by customer');

-- who may read ---------------------------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', 'debt') $$, '42501', null, 'anon cannot read followup_list');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a1000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', 'debt') $$, '42501', 'forbidden', 'a trainee cannot read followup_list');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a1000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', 'debt') $$, '42501', 'forbidden', 'a captain without desk_reports cannot read followup_list');
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', 'bogus') $$, '42501', 'forbidden', 'and learns nothing about the list name either');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a1000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', 'debt') $$, '42501', 'forbidden', 'the owner of another gym cannot read followup_list');
insert into rep select 'g2', public.followup_list('d1000000-0000-4000-8000-000000000002', 'debt');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a1000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000099', 'debt') $$, '42501', 'forbidden', 'an unknown gym is forbidden');
select throws_ok($$ select public.followup_list(null, 'debt') $$, '42501', 'forbidden', 'a null gym is forbidden');
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000003', 'debt') $$, '42501', 'forbidden', 'an owner of one gym cannot read a second gym');
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', 'bogus') $$, '22023', 'invalid_list', 'an unknown list is invalid_list');
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', null) $$, '22023', 'invalid_list', 'a null list is invalid_list');
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', '') $$, '22023', 'invalid_list', 'an empty list is invalid_list');
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', 'DEBT') $$, '22023', 'invalid_list', 'the list name is case sensitive');
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', 'debt'' or ''1''=''1') $$, '22023', 'invalid_list', 'a SQL-looking list is invalid_list');
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', 'debt; drop table public.desk_customers') $$, '22023', 'invalid_list', 'a statement in the list name is invalid_list');
insert into rep select 'owner_expiring', public.followup_list('d1000000-0000-4000-8000-000000000001', 'expiring');
insert into rep select 'owner_expired', public.followup_list('d1000000-0000-4000-8000-000000000001', 'expired');
insert into rep select 'owner_debt', public.followup_list('d1000000-0000-4000-8000-000000000001', 'debt');
insert into rep select 'owner_inactive', public.followup_list('d1000000-0000-4000-8000-000000000001', 'inactive');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a1000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
insert into rep select 'captain', public.followup_list('d1000000-0000-4000-8000-000000000001', 'debt');
insert into rep select 'captain_expiring', public.followup_list('d1000000-0000-4000-8000-000000000001', 'expiring');
insert into rep select 'captain_inactive', public.followup_list('d1000000-0000-4000-8000-000000000001', 'inactive');
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000002', 'debt') $$, '42501', 'forbidden', 'a captain with desk_reports cannot read another gym');
select throws_ok($$ select public.followup_list('d1000000-0000-4000-8000-000000000001', 'bogus') $$, '22023', 'invalid_list', 'a captain with desk_reports gets invalid_list for an unknown list');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a1000000-0000-4000-8000-000000000006","role":"authenticated","is_anonymous":false}';
insert into rep select 'cap_debt', public.followup_list('d1000000-0000-4000-8000-000000000003', 'debt');
insert into rep select 'cap_expiring', public.followup_list('d1000000-0000-4000-8000-000000000003', 'expiring');
reset role;
reset request.jwt.claims;

-- the owner reply ---------------------------------------------------------------------------------
select is((select jsonb_typeof(v) from rep where k = 'owner_debt'), 'object', 'the owner gets the lists');
select is((select v->>'date' from rep where k = 'owner_debt'), (select today::text from td), 'date is the business date in the gym zone');
select is((select v->>'list' from rep where k = 'owner_expiring'), 'expiring', 'the asked list is echoed');
select ok((select v->>'as_of' is not null from rep where k = 'owner_debt'), 'as_of is the desk last_seen_at');
select is((select v->'counts' from rep where k = 'owner_debt'),
          (select jsonb_build_object('expiring', count(*) filter (where list = 'expiring'), 'expired', count(*) filter (where list = 'expired'), 'debt', count(*) filter (where list = 'debt'), 'inactive', count(*) filter (where list = 'inactive'))
             from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td))), 'the counts are the four lists of today');
select is((select v->'contacted' from rep where k = 'owner_debt'),
          (select jsonb_build_object('expiring', count(*) filter (where list = 'expiring' and marked_at is not null), 'expired', count(*) filter (where list = 'expired' and marked_at is not null), 'debt', count(*) filter (where list = 'debt' and marked_at is not null), 'inactive', count(*) filter (where list = 'inactive' and marked_at is not null))
             from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td))), 'the contacted counts are the marked rows');
select is((select (v->'total')::int from rep where k = 'owner_debt'), (select (v->'counts'->>'debt')::int from rep where k = 'owner_debt'), 'total is the count of the asked list');
select is((select jsonb_array_length(v->'rows') from rep where k = 'owner_debt'), (select (v->'counts'->>'debt')::int from rep where k = 'owner_debt'), 'a list under the cap comes whole');
select is((select v->'truncated' from rep where k = 'owner_debt'), 'false'::jsonb, 'and is not truncated');
select is((select jsonb_agg(r->'debt' order by ord) from rep, jsonb_array_elements(v->'rows') with ordinality as t (r, ord) where k = 'owner_debt'),
          (select jsonb_agg(f.debt order by f.seq) from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td)) f where f.list = 'debt'), 'the rows are in the order of the list: the largest debt first');
select is((select jsonb_build_object('name', r->'name', 'phone', r->'phone', 'deleted', r->'deleted', 'debt', r->'debt', 'contacted', r->'contacted') from rep, jsonb_array_elements(v->'rows') r where k = 'owner_debt' and r->>'customer_id' = (select k.pre || 'c2' from cases k where k.c->>'name' = 'archived_and_anonymized_owe')),
          '{"name": "", "phone": null, "deleted": true, "debt": 70000, "contacted": null}'::jsonb, 'an anonymized member is a row without name or phone');
select is((select r - 'last_visit' - 'customer_id' from rep, jsonb_array_elements(v->'rows') r where k = 'owner_expiring' and r->>'customer_id' = 'lc1'),
          jsonb_build_object('name', 'Live <script>', 'phone', '01011112222', 'package', 'Monthly', 'end_date', (select (today + 1)::text from td), 'days', 1, 'debt', 0,
                             'archived', false, 'deleted', false,
                             'contacted', jsonb_build_object('at', to_jsonb(to_timestamp(2000 / 1000.0)), 'staff_name', 'Sara <b>', 'channel', 'other')),
          'an expiring row: the newest mark of its subscription wins, the name stays plain text');
select is((select r - 'last_visit' - 'customer_id' from rep, jsonb_array_elements(v->'rows') r where k = 'owner_expired' and r->>'customer_id' = 'lc2'),
          jsonb_build_object('name', '=Gone', 'phone', '0020 100 333 4444', 'package', 'Old monthly', 'end_date', (select (today - 16)::text from td), 'days', 16, 'debt', 0,
                             'archived', false, 'deleted', false,
                             'contacted', jsonb_build_object('at', to_jsonb(to_timestamp(5000 / 1000.0)), 'staff_name', 'Mona', 'channel', 'whatsapp')),
          'an expired row: only a mark of the expired list counts, not the expiring one');
select is((select r->'contacted'->>'channel' from rep, jsonb_array_elements(v->'rows') r where k = 'owner_debt' and r->>'customer_id' = 'lc3'), 'whatsapp', 'a debt mark of today counts');
select is((select r->'contacted' from rep, jsonb_array_elements(v->'rows') r where k = 'owner_debt' and r->>'customer_id' = (select k.pre || 'c1' from cases k where k.c->>'name' = 'unpaid_subscription')), 'null'::jsonb, 'a debt mark 8 days old does not count');
select is((select r->>'package' from rep, jsonb_array_elements(v->'rows') r where k = 'owner_debt' and r->>'customer_id' = 'lc3'), 'Late', 'a debt row shows the package of the latest subscription');
select is((select r->'end_date' from rep, jsonb_array_elements(v->'rows') r where k = 'owner_debt' and r->>'customer_id' = 'lc3'), 'null'::jsonb, 'and no end date');
select is((select array(select jsonb_object_keys(v->'templates') order by 1) from rep where k = 'owner_debt'), array['debt', 'expiring', 'inactive'], 'templates: only the string values of the four keys');
select is((select char_length(v->'templates'->>'debt') from rep where k = 'owner_debt'), 1000, 'a template is cut to 1000 characters');
select is((select v->'templates'->>'expiring' from rep where k = 'owner_debt'), 'Hi {name}', 'and the others are as stored');

-- the inactive list (D2a) ------------------------------------------------------------------------------
select is((select v->>'list' from rep where k = 'owner_inactive'), 'inactive', 'p_list inactive works for the owner and is echoed');
select is((select (v->>'total')::int from rep where k = 'owner_inactive'), (select (v->'counts'->>'inactive')::int from rep where k = 'owner_inactive'), 'the total is the inactive count');
select is((select jsonb_agg(r->'days' order by ord) from rep, jsonb_array_elements(v->'rows') with ordinality as t (r, ord) where k = 'owner_inactive'),
          (select jsonb_agg(f.days order by f.seq) from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td)) f where f.list = 'inactive'), 'the rows are in the order of the list');
select ok((select coalesce(bool_and((a->>'days')::int >= (b->>'days')::int), true)
             from rep, jsonb_array_elements(v->'rows') with ordinality as t1 (a, o1), jsonb_array_elements(v->'rows') with ordinality as t2 (b, o2)
            where k = 'owner_inactive' and o2 = o1 + 1), 'longest away first');
select is((select r - 'last_visit' - 'customer_id' - 'end_date' from rep, jsonb_array_elements(v->'rows') r where k = 'owner_inactive' and r->>'customer_id' = 'lc4'),
          jsonb_build_object('name', 'Away Thirty', 'phone', '01055556666', 'package', 'Quarterly', 'days', 30, 'debt', 0, 'archived', false, 'deleted', false,
                             'contacted', jsonb_build_object('at', to_jsonb(to_timestamp(7000 / 1000.0)), 'staff_name', 'Mona', 'channel', 'whatsapp')),
          'an inactive row: the row shape of expiring, days since the start for a member who never came, a mark of 6 days ago counts');
select is((select r->'contacted' from rep, jsonb_array_elements(v->'rows') r where k = 'owner_inactive' and r->>'customer_id' = 'lc5'), 'null'::jsonb, 'an inactive mark of 7 days ago does not count');
select is((select r->>'days' from rep, jsonb_array_elements(v->'rows') r where k = 'owner_inactive' and r->>'customer_id' = 'lc5'), '40', 'days since the start of the subscription for a member who never came');
select ok((select r->>'end_date' is not null from rep, jsonb_array_elements(v->'rows') r where k = 'owner_inactive' and r->>'customer_id' = 'lc4'), 'an inactive row has the end date of its subscription');
select is((select count(*)::int from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td)) a
            where a.list = 'inactive' and exists (select 1 from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td)) b where b.list = 'expiring' and b.customer_id = a.customer_id)), 0, 'nobody is in the expiring and the inactive list at once');
select is((select count(*)::int from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td)) a where a.list = 'inactive' and (a.archived or a.deleted)), 0, 'archived and anonymized members are not in the inactive list');
select is((select count(*)::int from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td), 'lc1') a where a.list = 'inactive'), 0, 'a member who ends tomorrow is not inactive');
select is((select marked_at from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td), 'lc4') where list = 'inactive'), 7000::bigint, 'the mark window: 6 days old is contacted');
select is((select marked_at from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td), 'lc5') where list = 'inactive'), null::bigint, 'the mark window: 7 days old is not');
select is((select marked_at from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today + 1 from td), 'lc4') where list = 'inactive'), null::bigint, 'the next day the 6 day old mark is 7 days old: gone');
select is((select (v->'counts'->>'inactive')::int > 1 from rep where k = 'owner_debt'), true, 'the counts of another list include inactive');
select is((select (v->'contacted'->>'inactive')::int from rep where k = 'owner_inactive'), (select count(*)::int from private.desk_followup('d1000000-0000-4000-8000-000000000001', (select today from td)) where list = 'inactive' and marked_at is not null), 'the contacted count includes inactive');
select is((select v->'templates'->>'inactive' from rep where k = 'owner_inactive'), 'Miss you {name}', 'the inactive template is returned');
select throws_ok($$ insert into public.desk_reminders (id, created_at, staff_id, tx_id, customer_id, list, subscription_id, channel, business_date, gym_id, desk_id, server_seq)
                    values ('rmx', 1, 'st1', 'tx-rmx', 'lc4', 'bogus', 'ls4', 'other', date '2026-12-01', 'd1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', nextval('sq')) $$,
                 '23514', null, 'the reminders list check still refuses an unknown list');

-- a captain with desk_reports: counts, never rows ----------------------------------------------------
select is((select jsonb_typeof(v) from rep where k = 'captain'), 'object', 'a captain with desk_reports gets the counts');
select is((select array(select jsonb_object_keys(v) order by 1) from rep where k = 'captain'), array['as_of', 'contacted', 'counts', 'date', 'list'], 'and only those keys');
select ok((select not (v::text ~ '"(name|phone|rows|templates|package|staff_name|customer_id|total|truncated|archived|deleted)"\s*:') from rep where k = 'captain'), 'key scan: no name, phone, row or template key anywhere in a captain reply');
select ok((select not (v::text ~ '"(name|phone|rows|templates|package|staff_name|customer_id)"\s*:') from rep where k = 'captain_expiring'), 'key scan on the expiring list too');
select ok((select not (v::text ~ ('(Live|Gone|Owes|01011112222|Hi \{name\}|' || repeat('x', 20) || ')')) from rep where k = 'captain'), 'no name, phone or template text in a captain reply');
select is((select v->'counts' from rep where k = 'captain'), (select v->'counts' from rep where k = 'owner_debt'), 'a captain sees the owner counts');
select is((select v->'contacted' from rep where k = 'captain'), (select v->'contacted' from rep where k = 'owner_debt'), 'and the contacted counts');
select is((select v->'counts' from rep where k = 'captain_expiring'), (select v->'counts' from rep where k = 'owner_debt'), 'whatever list is asked');
select is((select array(select jsonb_object_keys(v) order by 1) from rep where k = 'captain_inactive'), array['as_of', 'contacted', 'counts', 'date', 'list'], 'a captain asking for the inactive list gets only the counts');
select ok((select not (v::text ~ ('"(name|phone|rows|templates|package|staff_name|customer_id)"\s*:|Away')) from rep where k = 'captain_inactive'), 'no name, phone or row in a captain inactive reply');
select is((select v->'counts' from rep where k = 'captain_inactive'), (select v->'counts' from rep where k = 'owner_inactive'), 'and the owner counts');

-- no desk data, and the cap ----------------------------------------------------------------------------------
select is((select v - 'date' from rep where k = 'g2'),
          '{"list": "debt", "as_of": null, "rows": [], "total": 0, "counts": {"debt": 0, "expired": 0, "expiring": 0, "inactive": 0}, "contacted": {"debt": 0, "expired": 0, "expiring": 0, "inactive": 0}, "truncated": false, "templates": {}}'::jsonb,
          'a gym without desk data: zero counts, no rows, as_of null');
select is((select jsonb_build_object('total', v->'total', 'len', jsonb_array_length(v->'rows'), 'truncated', v->'truncated', 'debt', v->'counts'->'debt') from rep where k = 'cap_debt'),
          '{"total": 520, "len": 500, "truncated": true, "debt": 520}'::jsonb, 'at most 500 rows; total and truncated say how many there are');
select is((select jsonb_build_object('first', v->'rows'->0->'debt', 'last', v->'rows'->499->'debt') from rep where k = 'cap_debt'),
          '{"first": 620, "last": 121}'::jsonb, 'the 500 are the largest debts, in order');
select is((select jsonb_build_object('total', v->'total', 'len', jsonb_array_length(v->'rows'), 'truncated', v->'truncated') from rep where k = 'cap_expiring'),
          '{"total": 0, "len": 0, "truncated": false}'::jsonb, 'another list of that gym is empty and not truncated');

-- indexes: with sequential scans off, the lookups of desk_followup use the named indexes ------------------------
set local enable_seqscan = off;
select alike(pg_temp.plan($$ select id from public.desk_subscriptions s where s.gym_id = 'd1000000-0000-4000-8000-000000000001' and s.customer_id = 'lc1' $$), '%desk_subscriptions_customer_idx%'::text, 'the subscriptions of a customer use desk_subscriptions_customer_idx');
select alike(pg_temp.plan($$ select id from public.desk_subscription_events e where e.gym_id = 'd1000000-0000-4000-8000-000000000001' and e.subscription_id = 'ls1' $$), '%desk_subscription_events_sub_idx%'::text, 'the events of a subscription use desk_subscription_events_sub_idx');
select alike(pg_temp.plan($$ select id from public.desk_check_ins c where c.gym_id = 'd1000000-0000-4000-8000-000000000001' and c.subscription_id = 'ls1' $$), '%desk_check_ins_sub_idx%'::text, 'the check-ins of a subscription use desk_check_ins_sub_idx');
select alike(pg_temp.plan($$ select id from public.desk_payments p where p.gym_id = 'd1000000-0000-4000-8000-000000000001' and p.sale_id = 'a1' $$), '%desk_payments_sale_idx%'::text, 'the payments of a sale use desk_payments_sale_idx');
select alike(pg_temp.plan($$ select id from public.desk_sale_lines l where l.gym_id = 'd1000000-0000-4000-8000-000000000001' and l.sale_id = 'a1' $$), '%desk_sale_lines_sale_idx%'::text, 'the lines of a sale use desk_sale_lines_sale_idx');
select alike(pg_temp.plan($$ select id from public.desk_sales v where v.gym_id = 'd1000000-0000-4000-8000-000000000001' and v.kind = 'sale_void' and v.void_of = 'a1' $$), '%desk_sales_void_idx%'::text, 'the void of a sale uses desk_sales_void_idx');
select alike(pg_temp.plan($$ select id from public.desk_reminders r where r.gym_id = 'd1000000-0000-4000-8000-000000000001' and r.customer_id = 'lc1' and r.list = 'expiring' $$), '%desk_reminders_customer_idx%'::text, 'the marks of a customer use desk_reminders_customer_idx');
reset enable_seqscan;

-- the time limit rests on the role, not on the function
select ok((select exists (select 1 from pg_roles r, unnest(r.rolconfig) c where r.rolname = 'authenticated' and c like 'statement_timeout=%')), 'the authenticated role has a statement_timeout');
select ok((select not exists (select 1 from pg_proc p where p.proname in ('followup_list', 'desk_followup') and p.proconfig::text ilike '%statement_timeout%')), 'the functions set no statement_timeout of their own');

select * from finish();
rollback;
