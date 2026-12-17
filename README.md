Spree PayU
====================

PayU payment system for Spree 6.1 (branch `spree-6`; Spree 5 on `develop`). Allows to define separately following payment methods:
- PayU
- Payu Installment
  - Polish payments only
  - 300,00 - 20000,00 PLN*
- PayPo
  - Polish payments only 
  - 10,00 - 6000,00 PLN

\*w depends on variant.

The last Spree 4 supporting release is 1.7.x.

Install
=======

Add to your Gemfile:

    gem 'spree_payu'

and run

    bundle install

PayU.pl Settings
========

You'll have to set the following parameters:
  * payu_client_id
  * payu_pos_id
  * payu_second_key
  * payu_client_secret
  * return_url
  * return_status_url

Create a payment method of type *Spree::Gateway::Payu* (dashboard or Admin API).

Spree 6
=======

See `docs/SPREE6.md` (flow, statuses, Store API endpoints for the storefront) and
`docs/SPREE6-HOST.md` (host application changes). After upgrading run
`bin/rails spree_payu:metadata:backfill`.

Tests: `bundle exec rake test_app && bundle exec rspec` (Postgres, database `spree6_payu_test`).
I recommend to test it first - just select *test mode* in payment method settings and it will use sandbox platform instead of the production one.

Official Docs Reference
========
https://developers.payu.com/europe/pl/docs/get-started/