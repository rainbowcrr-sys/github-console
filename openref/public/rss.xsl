<?xml version="1.0" encoding="UTF-8"?>
<xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
<xsl:template match="/"><html><head><meta charset="utf-8"/><title>RSS</title>
<style>body{font-family:-apple-system,Segoe UI,sans-serif;max-width:760px;margin:40px auto;color:#1f2328;line-height:1.7}a{color:#0969da}li{padding:8px 0;border-bottom:1px solid #eaeef2}</style>
</head><body><h1><xsl:value-of select="rss/channel/title"/></h1>
<p><xsl:value-of select="rss/channel/description"/></p><ul>
<xsl:for-each select="rss/channel/item"><li><a href="{link}"><xsl:value-of select="title"/></a>
<div><small><xsl:value-of select="pubDate"/></small></div></li></xsl:for-each></ul></body></html></xsl:template>
</xsl:stylesheet>
