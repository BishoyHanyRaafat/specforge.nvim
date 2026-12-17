package router

import (
	"github.com/example/social-app/handlers"
	"github.com/gin-gonic/gin"
)

func SetupRouter(postHandler *handlers.PostHandler) *gin.Engine {
	r := gin.Default()
	api := r.Group("/api/v1")
	api.Use(AuthRequired())

	posts := api.Group("/posts")
	RegisterPostRoutes(posts, postHandler)

	return r
}

func RegisterPostRoutes(rg *gin.RouterGroup, h *handlers.PostHandler) {
	rg.POST("", h.CreatePost)
	rg.GET("/:id", h.GetPost)
	rg.DELETE("/:id", h.DeletePost)
}

func AuthRequired() gin.HandlerFunc {
	return func(c *gin.Context) {
		c.Next()
	}
}
