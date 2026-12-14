# This Python 3 example saves the page title in the data table in data.sqlite.
# You can use other libraries as long as you write the SQLite database in the
# current working directory. See https://morph.io/documentation/python

import sqlite3
import lxml.html
from urllib.request import urlopen

class Scraper:
    @staticmethod
    def run():
        # Read in a page
        with urlopen("https://example.com") as response:
            html = response.read()

        # Find something on the page using css selectors
        root = lxml.html.fromstring(html)

        # Create database connection
        conn = sqlite3.connect('data.sqlite')
        cursor = conn.cursor()

        # Create table if it doesn't exist
        cursor.execute('''
            CREATE TABLE IF NOT EXISTS data (
                name TEXT PRIMARY KEY
            )
        ''')

        for title in root.cssselect("title"):
            value = title.text_content().strip()
            # Write out to the sqlite database
            cursor.execute('''
                INSERT OR REPLACE INTO data (name) VALUES (?)
            ''', (value,))

        conn.commit()

        # An arbitrary query against the database
        cursor.execute("SELECT rowid AS id, name FROM data ORDER BY rowid DESC LIMIT 3")
        rows = cursor.fetchall()
        for row in rows:
            print(f"{row[0]}: {row[1]}")

        conn.close()

# Run the scraper whilst allowing this file to be imported in tests without auto-execution
if __name__ == '__main__':
    Scraper.run()
