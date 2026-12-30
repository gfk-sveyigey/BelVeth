import unittest
from scripts.shop_coverage import audit,read

class Coverage(unittest.TestCase):
    roster=read("data/roster/s19.json")
    def row(self,part,unit):
        return {'part':part,'labels':{'shop':[unit]}}
    def test_forms_not_merged(self):
        r=audit(self.roster,[self.row('p1','阿卡丽')],[])
        self.assertEqual(r['unresolved']['阿卡丽']['fit'],1)
        self.assertFalse(any(u['fit_slots'] for u in r['units']))
    def test_split(self):
        with self.assertRaises(ValueError):audit(self.roster,[self.row('p3','纳尔')],[])
    def test_cached_coverage(self):
        d='data/m2/'
        self.assertEqual(read('data/roster/shop-coverage.json'),audit(self.roster,read(d+'observations-v1.json'),read(d+'p3-audit.json')+read(d+'p3-events.json')))
