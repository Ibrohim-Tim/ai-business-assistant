import unittest
from urllib.parse import urlencode

from debt_requests import signatures


def line(path, query, method="GET"):
    return f'[GIN] 2026/09/29 | 200 | 1ms | 127.0.0.1 | {method:6} "{path}?{urlencode(query)}"'


class DebtRequestsTest(unittest.TestCase):
    target = "ООО «Тест»"
    overview = dict(side="customers", sort="name", filter="overdue",
                    limit=10, offset=0, hide_small=0, hide_advances=0)

    def test_reads_exact_routes_and_order_without_returning_the_name(self):
        entries = [
            line("/v1/charts/series", {"metric": "receivables_debtors"}),
            line("/v1/debts", self.overview),
            line("/v1/debts", dict(self.overview, q=self.target.lower())),
            line("/v1/debts/counterparty", {"side": "customers", "name": self.target}),
            line("/v1/debts", dict(self.overview, side="suppliers", filter="all")),
        ]
        self.assertEqual(list(signatures(entries, self.target)), [
            "list/customers/name/overdue", "list/customers/name/overdue/search",
            "card/customers", "list/suppliers/name/all",
        ])

    def test_rejects_an_age_bucket_a_mismatched_name_and_a_term_write(self):
        entries = [
            line("/v1/debts", dict(self.overview, bucket="0_30")),
            line("/v1/debts", dict(self.overview, q="чужое имя")),
            line("/v1/debts", dict(self.overview, offset=10)),
            line("/v1/debts/counterparty", {"side": "customers", "name": "Другое ООО"}),
            line("/v1/debts/term", {"side": "customers"}, method="PUT"),
        ]
        self.assertEqual(list(signatures(entries, self.target)), ["unexpected"] * len(entries))
