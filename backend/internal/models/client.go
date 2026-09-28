package models

type Client struct {
	BaseModel
	Name     string `gorm:"type:varchar(255);not null;uniqueIndex" json:"name"`
	Industry string `gorm:"type:varchar(255)" json:"industry,omitempty"`
}
